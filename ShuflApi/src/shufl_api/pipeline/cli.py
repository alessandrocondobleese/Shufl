"""CLI entry point (`shufl-pipeline`) for all catalog, Neo4j, LLM, embedding & API stages."""

from __future__ import annotations

import argparse
import asyncio
import json
import logging
import sys
from dataclasses import asdict
from pathlib import Path

import uvicorn

from shufl_api.catalog.auditor import audit_enriched_catalog
from shufl_api.catalog.images import download_artworks
from shufl_api.catalog.ios_exporter import export_ios_bundle
from shufl_api.catalog.service import build_enriched_catalog, extract_raw_cards
from shufl_api.config import get_settings
from shufl_api.meta.service import run_recompute_meta_from_settings
from shufl_api.pipeline.audit_graph import run_graph_audit
from shufl_api.pipeline.distill_effects import run_distillation_stage
from shufl_api.pipeline.embed_nodes import run_embedding_stage
from shufl_api.pipeline.ingest_deterministic import run_deterministic_ingest_from_settings
from shufl_api.pipeline.materialize_synergies import run_materialize_stage
from shufl_api.pipeline.migrate_aura import transfer_embeddings
from shufl_api.pipeline.orchestrator import ALL_STAGES, PipelineOrchestrator
from shufl_api.pipeline.schema_init import init_schema_from_settings

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s - %(levelname)s - %(name)s - %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)
logging.getLogger("httpx").setLevel(logging.WARNING)
logging.getLogger("neo4j.notifications").setLevel(logging.WARNING)
logger = logging.getLogger("shufl_api.cli")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="shufl-pipeline",
        description="ShuflApi Gundam TCG Catalog, Neo4j Knowledge Graph & GraphRAG CLI.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    # Stage 1a: extract
    p_ext = sub.add_parser("extract", help="Scrape gundam-gcg.com metadata into raw_cards.json.")
    p_ext.add_argument("--only-new", action="store_true", help="Skip already cached card URLs.")
    p_ext.add_argument("--concurrency", type=int, default=24)
    p_ext.add_argument("--raw-json", type=Path, default=None)

    # Stage 1b: download-images (optional)
    p_img = sub.add_parser("download-images", help="Download unique variant artworks into cache.")
    p_img.add_argument("--concurrency", type=int, default=24)
    p_img.add_argument("--raw-json", type=Path, default=None)
    p_img.add_argument("--images-dir", type=Path, default=None)

    # Stage 1a: build enriched catalog
    p_bld = sub.add_parser(
        "build", help="Normalize raw_cards.json into catalog_enriched.json (no images required)."
    )
    p_bld.add_argument("--raw-json", type=Path, default=None)
    p_bld.add_argument("--output-json", type=Path, default=None)
    p_bld.add_argument("--images-dir", type=Path, default=None)

    # Catalog Audit
    p_aud = sub.add_parser("audit", help="Run integrity audit on catalog_enriched.json.")
    p_aud.add_argument("--catalog-json", type=Path, default=None)
    p_aud.add_argument("--bundle-dir", type=Path, default=None)

    # Optional iOS export
    p_ios = sub.add_parser(
        "export-ios", help="Export strict schemaVersion=1 catalog.json + CardImages.bundle for iOS."
    )
    p_ios.add_argument("--target", type=Path, required=True)
    p_ios.add_argument("--catalog-json", type=Path, default=None)
    p_ios.add_argument("--images-dir", type=Path, default=None)

    # Neo4j schema init
    sub.add_parser("init-schema", help="Apply Neo4j constraints and scalar/fulltext/vector indexes.")

    # Stage 2: deterministic graph ingest
    p_ing = sub.add_parser("ingest", help="Idempotently load catalog_enriched.json into Neo4j.")
    p_ing.add_argument("--catalog-json", type=Path, default=None)

    # Stage 3: LLM distillation
    p_dis = sub.add_parser(
        "distill", help="Distill card effects with LLM under strict Pydantic taxonomy + SQLite cache."
    )
    p_dis.add_argument("--concurrency", type=int, default=2)
    p_dis.add_argument("--batch-size", type=int, default=12)
    p_dis.add_argument("--rpm", type=float, default=12.0)
    p_dis.add_argument("--limit", type=int, default=None, help="Optional cap on effects to process.")
    p_dis.add_argument(
        "--golden-only",
        action="store_true",
        help="Distill only the curated golden_set.json cards for fast validation.",
    )
    p_dis.add_argument(
        "--no-neo4j",
        action="store_true",
        help="Populate SQLite cache without writing to Neo4j.",
    )

    # Stage 4a: Embeddings
    p_emb = sub.add_parser("embed", help="Generate multilingual vector embeddings in Neo4j.")
    p_emb.add_argument("--force", action="store_true", help="Re-embed all nodes even if cached.")
    p_emb.add_argument("--chunk-size", type=int, default=40)
    p_emb.add_argument(
        "--delay",
        type=float,
        default=26.0,
        help="Seconds between embedding chunks (default 26s fits Gemini 100/min free tier).",
    )
    p_emb.add_argument("--limit", type=int, default=None)
    p_emb.add_argument("--set-code", default=None, help="Optional filter e.g. EB01.")

    # Stage 4b: Derived synergies & counters
    sub.add_parser("derive", help="Materialize SYNERGIZES_WITH and COUNTERS edges via Cypher.")

    # Stage 5: Graph Audit
    sub.add_parser("audit-graph", help="Run Neo4j graph integrity & Golden Set verification.")

    # Layer v2: Recompute Meta (Co-occurrence PMI + GDS Leiden + Core/Flex Slots)
    p_meta = sub.add_parser(
        "recompute-meta",
        help="Recompute Layer v2 CO_OCCURS_WITH (PMI), GDS Archetypes & Core/Flex SLOT_PROFILE.",
    )
    p_meta.add_argument("--format", dest="format_code", default="STANDARD")
    p_meta.add_argument("--min-support", type=int, default=2)

    # Full orchestrated pipeline
    p_run = sub.add_parser("run", help="Run end-to-end delta-aware pipeline stages.")
    p_run.add_argument("--only-new", action="store_true", default=True)
    p_run.add_argument("--with-images", action="store_true")
    p_run.add_argument("--force-embed", action="store_true")
    p_run.add_argument("--concurrency", type=int, default=8)
    p_run.add_argument(
        "--stages",
        nargs="+",
        default=list(ALL_STAGES),
        choices=list(ALL_STAGES),
    )

    # AuraDB embedding migration helper (0 API cost)
    p_tr = sub.add_parser(
        "transfer-embeddings",
        help="Copy existing Card/Effect embeddings from a source Neo4j (e.g. local Docker) to AuraDB.",
    )
    p_tr.add_argument("--source-uri", default="bolt://localhost:7687")
    p_tr.add_argument("--source-user", default="neo4j")
    p_tr.add_argument("--source-password", default="shufl_dev_password")
    p_tr.add_argument("--source-db", default="neo4j")
    p_tr.add_argument("--target-uri", default=None, help="Defaults to NEO4J_URI from .env")
    p_tr.add_argument("--target-user", default=None, help="Defaults to NEO4J_USER from .env")
    p_tr.add_argument("--target-password", default=None, help="Defaults to NEO4J_PASSWORD from .env")
    p_tr.add_argument("--target-db", default=None, help="Defaults to NEO4J_DATABASE from .env")

    # Serve FastAPI
    p_srv = sub.add_parser("serve", help="Start FastAPI server.")
    p_srv.add_argument("--host", default="127.0.0.1")
    p_srv.add_argument("--port", type=int, default=8000)

    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    settings = get_settings()

    if args.command == "extract":
        raw_path = args.raw_json or settings.resolved_raw_cards_path
        extract_raw_cards(raw_path, only_new=args.only_new, concurrency=args.concurrency)
        return 0

    if args.command == "download-images":
        raw_path = args.raw_json or settings.resolved_raw_cards_path
        images_dir = args.images_dir or settings.resolved_images_cache_dir
        stats = download_artworks(raw_path, images_dir, concurrency=args.concurrency)
        return 1 if stats["failed"] > 0 else 0

    if args.command == "build":
        raw_path = args.raw_json or settings.resolved_raw_cards_path
        out_path = args.output_json or settings.resolved_catalog_enriched_path
        images_dir = args.images_dir or settings.resolved_images_cache_dir
        _, _, report = build_enriched_catalog(raw_path, out_path, images_dir=images_dir)
        return 0 if report.passed else 1

    if args.command == "audit":
        cat_path = args.catalog_json or settings.resolved_catalog_enriched_path
        report = audit_enriched_catalog(cat_path, bundle_dir=args.bundle_dir)
        return 0 if report.passed else 1

    if args.command == "export-ios":
        cat_path = args.catalog_json or settings.resolved_catalog_enriched_path
        images_dir = args.images_dir or settings.resolved_images_cache_dir
        export_ios_bundle(cat_path, images_dir, args.target)
        return 0

    if args.command == "init-schema":
        init_schema_from_settings(settings)
        return 0

    if args.command == "ingest":
        override = str(args.catalog_json) if args.catalog_json else None
        run_deterministic_ingest_from_settings(settings, catalog_path_override=override)
        return 0

    if args.command == "distill":
        card_filter: set[str] | None = None
        if args.golden_only:
            g_doc = json.loads(settings.resolved_golden_set_path.read_text(encoding="utf-8"))
            card_filter = {c["card_code"] for c in g_doc.get("cases") or []}
        stats = asyncio.run(
            run_distillation_stage(
                settings,
                concurrency=args.concurrency,
                batch_size=args.batch_size,
                rpm=args.rpm,
                card_codes_filter=card_filter,
                limit=args.limit,
                write_neo4j=not args.no_neo4j,
            )
        )
        print(json.dumps(asdict(stats), indent=2))
        return 0 if stats.failed == 0 else 1

    if args.command == "embed":
        stats = asyncio.run(
            run_embedding_stage(
                settings,
                force_all=args.force,
                chunk_size=args.chunk_size,
                delay_seconds=args.delay,
                limit=args.limit,
                set_code_filter=args.set_code,
            )
        )
        print(json.dumps(asdict(stats), indent=2))
        return 0

    if args.command == "derive":
        stats = run_materialize_stage(settings)
        print(json.dumps(asdict(stats), indent=2))
        return 0

    if args.command == "audit-graph":
        rep = run_graph_audit(settings)
        print(json.dumps(asdict(rep), indent=2, ensure_ascii=False))
        return 0 if rep.passed else 1

    if args.command == "recompute-meta":
        res = run_recompute_meta_from_settings(
            settings,
            format_code=args.format_code,
            min_support_decks=args.min_support,
        )
        print(json.dumps(res, indent=2, ensure_ascii=False))
        return 0

    if args.command == "run":
        orch = PipelineOrchestrator(settings)
        state = orch.create_run(args.stages)
        final = asyncio.run(
            orch.execute_run(
                state,
                only_new=args.only_new,
                with_images=args.with_images,
                distill_concurrency=args.concurrency,
                force_embed=args.force_embed,
            )
        )
        print(json.dumps(asdict(final), indent=2, ensure_ascii=False))
        return 0 if final.status == "completed" else 1

    if args.command == "transfer-embeddings":
        stats = transfer_embeddings(
            source_uri=args.source_uri,
            source_user=args.source_user,
            source_password=args.source_password,
            source_database=args.source_db,
            target_uri=args.target_uri or settings.neo4j_uri,
            target_user=args.target_user or settings.neo4j_user,
            target_password=args.target_password or settings.neo4j_password,
            target_database=args.target_db or settings.neo4j_database,
        )
        print(json.dumps(asdict(stats), indent=2))
        return 0

    if args.command == "serve":
        uvicorn.run("shufl_api.api.main:app", host=args.host, port=args.port, reload=False)
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
