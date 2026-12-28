"""End-to-end delta-aware pipeline orchestrator (CLI + FastAPI Admin background jobs)."""

from __future__ import annotations

import asyncio
import logging
import uuid
from dataclasses import asdict, dataclass, field
from datetime import UTC, datetime
from typing import Any

from neo4j import GraphDatabase

from shufl_api.catalog.images import download_artworks
from shufl_api.catalog.models import EnrichedCatalogDocument
from shufl_api.catalog.service import build_enriched_catalog, extract_raw_cards
from shufl_api.config import Settings
from shufl_api.pipeline.audit_graph import audit_neo4j_graph
from shufl_api.pipeline.distill_cache import DistillationCache
from shufl_api.pipeline.distill_effects import (
    distill_catalog_effects,
    write_distilled_effects_to_neo4j,
)
from shufl_api.pipeline.embed_nodes import embed_graph_nodes
from shufl_api.pipeline.ingest_deterministic import ingest_deterministic_to_neo4j
from shufl_api.pipeline.materialize_synergies import materialize_derived_edges
from shufl_api.pipeline.schema_init import apply_schema
from shufl_api.providers.factory import create_embedding_provider, create_llm_provider

logger = logging.getLogger("shufl_api.pipeline.orchestrator")

ALL_STAGES = ("extract", "build", "schema", "ingest", "distill", "embed", "derive", "audit")


@dataclass
class PipelineRunState:
    run_id: str
    status: str = "pending"
    started_at: str = ""
    finished_at: str | None = None
    stages: list[str] = field(default_factory=list)
    summary: dict[str, Any] = field(default_factory=dict)
    error: str | None = None


class PipelineOrchestrator:
    """Serialized runner ensuring only one sync job mutates Neo4j at a time."""

    def __init__(self, settings: Settings) -> None:
        self._settings = settings
        self._lock = asyncio.Lock()
        self._runs: dict[str, PipelineRunState] = {}

    def get_run(self, run_id: str) -> PipelineRunState | None:
        return self._runs.get(run_id)

    def create_run(self, stages: list[str]) -> PipelineRunState:
        run_id = str(uuid.uuid4())
        state = PipelineRunState(
            run_id=run_id,
            status="queued",
            started_at=datetime.now(UTC).isoformat(),
            stages=stages,
        )
        self._runs[run_id] = state
        return state

    async def execute_run(
        self,
        state: PipelineRunState,
        *,
        only_new: bool = True,
        with_images: bool = False,
        distill_concurrency: int = 2,
        distill_batch_size: int = 12,
        distill_rpm: float = 12.0,
        force_embed: bool = False,
    ) -> PipelineRunState:
        async with self._lock:
            state.status = "running"
            settings = self._settings
            stages = set(state.stages)
            try:
                if "extract" in stages:
                    await asyncio.to_thread(
                        extract_raw_cards,
                        settings.resolved_raw_cards_path,
                        only_new=only_new,
                    )
                    state.summary["extract"] = "ok"

                if with_images:
                    img_stats = await asyncio.to_thread(
                        download_artworks,
                        settings.resolved_raw_cards_path,
                        settings.resolved_images_cache_dir,
                    )
                    state.summary["images"] = img_stats

                if "build" in stages:
                    doc, diff, audit_rep = await asyncio.to_thread(
                        build_enriched_catalog,
                        settings.resolved_raw_cards_path,
                        settings.resolved_catalog_enriched_path,
                        images_dir=settings.resolved_images_cache_dir,
                    )
                    state.summary["build"] = {
                        "total_cards": doc.total_cards,
                        "total_variants": doc.total_variants,
                        "audit_passed": audit_rep.passed,
                        "diff": asdict(diff) if diff else None,
                    }

                needs_neo4j = bool(stages & {"schema", "ingest", "distill", "embed", "derive", "audit"})
                if needs_neo4j:
                    driver = GraphDatabase.driver(
                        settings.neo4j_uri,
                        auth=(settings.neo4j_user, settings.neo4j_password),
                    )
                    try:
                        await asyncio.to_thread(driver.verify_connectivity)

                        if "schema" in stages:
                            ddl_count = await asyncio.to_thread(apply_schema, driver, settings)
                            state.summary["schema"] = {"statements": ddl_count}

                        doc_loaded: EnrichedCatalogDocument | None = None
                        if stages & {"ingest", "distill"}:
                            cat_text = settings.resolved_catalog_enriched_path.read_text(
                                encoding="utf-8"
                            )
                            doc_loaded = EnrichedCatalogDocument.model_validate_json(cat_text)

                        if "ingest" in stages and doc_loaded is not None:
                            ing_stats = await asyncio.to_thread(
                                ingest_deterministic_to_neo4j, driver, settings, doc_loaded
                            )
                            state.summary["ingest"] = asdict(ing_stats)

                        if "distill" in stages and doc_loaded is not None:
                            llm = create_llm_provider(settings)
                            cache = DistillationCache(settings.resolved_distillation_cache_path)
                            try:
                                records, d_stats = await distill_catalog_effects(
                                    doc_loaded,
                                    llm,
                                    cache,
                                    concurrency=distill_concurrency,
                                    batch_size=distill_batch_size,
                                    rpm=distill_rpm,
                                )
                                if records:
                                    await asyncio.to_thread(
                                        write_distilled_effects_to_neo4j, driver, settings, records
                                    )
                                state.summary["distill"] = asdict(d_stats)
                            finally:
                                cache.close()
                                await llm.aclose()

                        if "embed" in stages:
                            emb = create_embedding_provider(settings)
                            try:
                                e_stats = await embed_graph_nodes(
                                    driver, settings, emb, force_all=force_embed
                                )
                                state.summary["embed"] = asdict(e_stats)
                            finally:
                                await emb.aclose()

                        if "derive" in stages:
                            der_stats = await asyncio.to_thread(
                                materialize_derived_edges, driver, settings
                            )
                            state.summary["derive"] = asdict(der_stats)

                        if "audit" in stages:
                            g_rep = await asyncio.to_thread(audit_neo4j_graph, driver, settings)
                            state.summary["audit"] = asdict(g_rep)
                    finally:
                        driver.close()

                state.status = "completed"
                state.finished_at = datetime.now(UTC).isoformat()
                return state
            except Exception as exc:
                logger.exception("Pipeline run %s failed", state.run_id)
                state.status = "failed"
                state.error = str(exc)
                state.finished_at = datetime.now(UTC).isoformat()
                return state
