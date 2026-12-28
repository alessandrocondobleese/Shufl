"""Stage 3: Batched, rate-limited LLM effect distillation with strict Pydantic taxonomy & SQLite cache."""

from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass
from typing import Any

import httpx
from neo4j import Driver, GraphDatabase
from pydantic import BaseModel, Field

from shufl_api.catalog.models import EnrichedCard, EnrichedCatalogDocument
from shufl_api.config import Settings
from shufl_api.pipeline.distill_cache import DistillationCache
from shufl_api.pipeline.effect_preprocess import PreprocessedEffect, preprocess_card_effects
from shufl_api.providers.base import LLMProvider
from shufl_api.providers.factory import create_llm_provider
from shufl_api.taxonomy.gundam_tcg import (
    GAMESTATE_DEFINITIONS,
    MECHANIC_DEFINITIONS,
    DistilledEffectSchema,
    build_taxonomy_prompt_reference,
)

logger = logging.getLogger("shufl_api.pipeline.distill")

DISTILLATION_PROMPT_VERSION = "v1.0"

SYSTEM_PROMPT = (
    "You are an expert Gundam TCG rules analyst extracting structured mechanical knowledge "
    "from card effect clauses for a Neo4j Knowledge Graph.\n"
    "Rules:\n"
    "1. Use ONLY the allowed MechanicCode, GameStateCode, and KeywordName values listed below.\n"
    "2. Separate what the effect PRODUCES (`produces_states`, e.g. resting an enemy produces ENEMY_RESTED, "
    "dealing damage produces ENEMY_DAMAGED, milling produces TRASH_POPULATED, healing/Repair produces SELF_HEALED, "
    "deploying tokens produces WIDE_BOARD_TOKENS) from what the effect REQUIRES as a condition or fuel "
    "(`requires_states`, e.g. 'If 3 or more rested Units' requires MULTIPLE_RESTED_BOARD, "
    "'Choose 1 damaged enemy Unit' requires ENEMY_DAMAGED, 'Development N / Exile from trash' requires TRASH_POPULATED, "
    "'While a friendly Blocker is in play' requires FRIENDLY_BLOCKER_IN_PLAY).\n"
    "3. Capture explicit keyword counters in `counters_keywords` (e.g. 'deal damage to enemy Unit with <Blocker>' -> "
    "Blocker/damage; 'return enemy Unit with <Repair>' -> Repair/bounce; 'can't activate <Blocker>' -> Blocker/disable; "
    "High-Maneuver -> Blocker/bypass).\n"
    "4. If an effect grants a keyword to itself or another friendly Unit, include both `GRANT_KEYWORD` in `mechanics` "
    "and an entry in `grants_keywords`.\n"
    "5. Keep `summary` concise, accurate, and in English.\n"
    "6. Preserve the exact `effect_id` for every item in the batch.\n\n"
    + build_taxonomy_prompt_reference()
)


class BatchEffectItem(BaseModel):
    effect_id: str
    result: DistilledEffectSchema


class BatchDistilledResponse(BaseModel):
    items: list[BatchEffectItem] = Field(default_factory=list)


def build_effect_user_prompt(card: EnrichedCard, effect: PreprocessedEffect) -> str:
    trigs = ", ".join(t.raw for t in effect.triggers) or "Continuous"
    traits = ", ".join(card.traits) or "None"
    return (
        f"effect_id: {effect.id}\n"
        f"Card: [{card.code}] {card.name} | Types: {' / '.join(card.types)} | "
        f"Color: {card.color or 'Colorless'} | Lv.{card.level} Cost {card.cost} AP {card.ap}/HP {card.hp}\n"
        f"Traits: {traits} | Triggers: {trigs} | ActCost: {effect.activation_cost} | "
        f"OncePerTurn: {effect.once_per_turn}\n"
        f"Effect Text: {effect.raw_description}"
    )


def build_batch_user_prompt(batch: list[tuple[EnrichedCard, PreprocessedEffect]]) -> str:
    blocks = [build_effect_user_prompt(card, eff) for card, eff in batch]
    return (
        f"Analyze all {len(batch)} Gundam TCG effect clauses below and return a JSON object "
        f"`{{\"items\": [...]}}` with one entry per `effect_id`.\n\n"
        + "\n\n---\n\n".join(blocks)
    )


@dataclass
class DistilledEffectRecord:
    effect_id: str
    card_code: str
    effect_hash: str
    model_name: str
    data: DistilledEffectSchema


@dataclass
class DistillationStats:
    total_effects: int
    cache_hits: int
    llm_calls: int
    llm_effects_distilled: int
    failed: int
    low_confidence: int


class _AsyncRateLimiter:
    """Simple token-interval limiter to respect RPM quotas (e.g. Gemini free tier 15 RPM)."""

    def __init__(self, rpm: float) -> None:
        self._min_interval = 60.0 / max(rpm, 1.0)
        self._lock = asyncio.Lock()
        self._next_allowed = 0.0

    async def acquire(self) -> None:
        async with self._lock:
            now = time.monotonic()
            if now < self._next_allowed:
                await asyncio.sleep(self._next_allowed - now)
            self._next_allowed = max(time.monotonic(), self._next_allowed) + self._min_interval


async def distill_catalog_effects(
    doc: EnrichedCatalogDocument,
    provider: LLMProvider,
    cache: DistillationCache,
    *,
    concurrency: int = 2,
    batch_size: int = 12,
    rpm: float = 12.0,
    card_codes_filter: set[str] | None = None,
    limit: int | None = None,
) -> tuple[list[DistilledEffectRecord], DistillationStats]:
    """
    Distill effects with per-effect SQLite caching, multi-effect batching, and RPM throttling.
    Batching ~12-20 effects per call reduces token overhead and fits comfortably inside 15 RPM quotas.
    """
    jobs: list[tuple[EnrichedCard, PreprocessedEffect]] = []
    for card in doc.cards:
        if card_codes_filter is not None and card.code not in card_codes_filter:
            continue
        for eff in preprocess_card_effects(card):
            jobs.append((card, eff))
            if limit is not None and len(jobs) >= limit:
                break
        if limit is not None and len(jobs) >= limit:
            break

    records: list[DistilledEffectRecord] = []
    uncached: list[tuple[EnrichedCard, PreprocessedEffect]] = []
    cache_hits = 0

    for card, eff in jobs:
        cached = cache.get(eff.effect_hash, DISTILLATION_PROMPT_VERSION)
        if cached is not None:
            model_name, schema_obj = cached
            records.append(
                DistilledEffectRecord(
                    effect_id=eff.id,
                    card_code=card.code,
                    effect_hash=eff.effect_hash,
                    model_name=model_name,
                    data=schema_obj,
                )
            )
            cache_hits += 1
        else:
            uncached.append((card, eff))

    logger.info(
        "Distillation queue: %d total effects (%d cached, %d to distill in batches of %d)",
        len(jobs),
        cache_hits,
        len(uncached),
        max(1, batch_size),
    )

    llm_calls = 0
    llm_effects_distilled = 0
    failed = 0

    if uncached:
        eff_batch_size = max(1, batch_size)
        batches = [
            uncached[i : i + eff_batch_size] for i in range(0, len(uncached), eff_batch_size)
        ]
        sem = asyncio.Semaphore(max(1, concurrency))
        limiter = _AsyncRateLimiter(rpm=rpm)

        async def process_batch(
            batch_idx: int, batch: list[tuple[EnrichedCard, PreprocessedEffect]]
        ) -> tuple[list[DistilledEffectRecord], int, int]:
            nonlocal llm_calls
            by_id = {eff.id: (card, eff) for card, eff in batch}
            async with sem:
                await limiter.acquire()
                llm_calls += 1
                try:
                    if len(batch) == 1:
                        card, eff = batch[0]
                        single = await provider.generate_structured(
                            system_prompt=SYSTEM_PROMPT,
                            user_prompt=build_effect_user_prompt(card, eff),
                            schema=DistilledEffectSchema,
                            temperature=0.0,
                        )
                        parsed_items = [BatchEffectItem(effect_id=eff.id, result=single)]
                    else:
                        resp = await provider.generate_structured(
                            system_prompt=SYSTEM_PROMPT,
                            user_prompt=build_batch_user_prompt(batch),
                            schema=BatchDistilledResponse,
                            temperature=0.0,
                        )
                        parsed_items = resp.items
                except (httpx.HTTPError, RuntimeError, ValueError, OSError) as exc:
                    logger.error("Batch %d/%d failed: %s", batch_idx, len(batches), exc)
                    return [], 0, len(batch)

            out_recs: list[DistilledEffectRecord] = []
            seen_ids: set[str] = set()
            for item in parsed_items:
                if item.effect_id not in by_id or item.effect_id in seen_ids:
                    continue
                seen_ids.add(item.effect_id)
                card, eff = by_id[item.effect_id]
                cache.put(
                    effect_hash=eff.effect_hash,
                    prompt_version=DISTILLATION_PROMPT_VERSION,
                    model_name=provider.model_name,
                    result=item.result,
                )
                out_recs.append(
                    DistilledEffectRecord(
                        effect_id=eff.id,
                        card_code=card.code,
                        effect_hash=eff.effect_hash,
                        model_name=provider.model_name,
                        data=item.result,
                    )
                )

            missing_count = len(batch) - len(out_recs)
            if missing_count > 0:
                missing_ids = sorted(set(by_id.keys()) - seen_ids)
                logger.warning(
                    "Batch %d/%d missed %d effect(s): %s",
                    batch_idx,
                    len(batches),
                    missing_count,
                    missing_ids[:5],
                )
            return out_recs, len(out_recs), missing_count

        tasks = [
            asyncio.create_task(process_batch(idx, b))
            for idx, b in enumerate(batches, start=1)
        ]
        for done_batches, fut in enumerate(asyncio.as_completed(tasks), start=1):
            batch_recs, ok_cnt, fail_cnt = await fut
            records.extend(batch_recs)
            llm_effects_distilled += ok_cnt
            failed += fail_cnt
            logger.info(
                "Distillation batches: %d/%d · distilled=%d cached=%d failed=%d",
                done_batches,
                len(batches),
                llm_effects_distilled,
                cache_hits,
                failed,
            )

    low_conf = sum(1 for r in records if r.data.confidence == "low")
    stats = DistillationStats(
        total_effects=len(jobs),
        cache_hits=cache_hits,
        llm_calls=llm_calls,
        llm_effects_distilled=llm_effects_distilled,
        failed=failed,
        low_confidence=low_conf,
    )
    return records, stats


def write_distilled_effects_to_neo4j(
    driver: Driver,
    settings: Settings,
    records: list[DistilledEffectRecord],
) -> None:
    """Persist closed-taxonomy `:Mechanic`, `:GameState`, and semantic edges into Neo4j."""
    mech_nodes = [
        {"code": code.value, "family": fam, "description": desc}
        for code, (fam, desc) in MECHANIC_DEFINITIONS.items()
    ]
    state_nodes = [
        {"code": code.value, "description": desc}
        for code, desc in GAMESTATE_DEFINITIONS.items()
    ]

    effect_meta_rows: list[dict[str, Any]] = []
    uses_mech_rows: list[dict[str, Any]] = []
    produces_rows: list[dict[str, Any]] = []
    requires_rows: list[dict[str, Any]] = []
    grants_kw_rows: list[dict[str, Any]] = []
    counters_kw_rows: list[dict[str, Any]] = []
    counters_state_rows: list[dict[str, Any]] = []

    for rec in records:
        d = rec.data
        effect_meta_rows.append(
            {
                "id": rec.effect_id,
                "summary": d.summary,
                "confidence": d.confidence,
                "model": rec.model_name,
                "version": DISTILLATION_PROMPT_VERSION,
            }
        )
        for m in d.mechanics:
            uses_mech_rows.append(
                {
                    "effectId": rec.effect_id,
                    "mechanic": m.mechanic.value,
                    "targetOwner": m.target_owner,
                    "targetType": m.target_type,
                    "targetMaxLv": m.target_max_lv,
                    "targetMinLv": m.target_min_lv,
                    "targetMaxHp": m.target_max_hp,
                    "magnitude": m.magnitude,
                    "duration": m.duration,
                    "isCost": m.is_cost,
                    "isOptional": m.is_optional,
                }
            )
        for ps in d.produces_states:
            produces_rows.append(
                {
                    "effectId": rec.effect_id,
                    "state": ps.state.value,
                    "strength": ps.strength,
                }
            )
        for rs in d.requires_states:
            requires_rows.append(
                {
                    "effectId": rec.effect_id,
                    "state": rs.state.value,
                    "isHardCondition": rs.is_hard_condition,
                }
            )
        for gk in d.grants_keywords:
            grants_kw_rows.append(
                {
                    "effectId": rec.effect_id,
                    "keyword": gk.keyword.value,
                    "value": gk.value,
                    "targetOwner": gk.target_owner,
                    "duration": gk.duration,
                }
            )
        for ck in d.counters_keywords:
            counters_kw_rows.append(
                {
                    "effectId": rec.effect_id,
                    "keyword": ck.keyword.value,
                    "mechanism": ck.mechanism,
                }
            )
        for cs in d.counters_states:
            counters_state_rows.append(
                {
                    "effectId": rec.effect_id,
                    "state": cs.value,
                }
            )

    def batches(rows: list[dict[str, Any]], size: int = 500) -> list[list[dict[str, Any]]]:
        return [rows[i : i + size] for i in range(0, len(rows), size)]

    with driver.session(database=settings.neo4j_database) as session:
        session.run(
            "UNWIND $rows AS row MERGE (m:Mechanic {code: row.code}) "
            "SET m.family = row.family, m.description = row.description",
            rows=mech_nodes,
        ).consume()
        session.run(
            "UNWIND $rows AS row MERGE (s:GameState {code: row.code}) "
            "SET s.description = row.description",
            rows=state_nodes,
        ).consume()

        updated_ids = [r.effect_id for r in records]
        for id_batch in [updated_ids[i : i + 500] for i in range(0, len(updated_ids), 500)]:
            session.run(
                """
                UNWIND $ids AS eid
                MATCH (e:Effect {id: eid})-[r:USES_MECHANIC|PRODUCES_STATE|REQUIRES_STATE|
                      GRANTS_KEYWORD|COUNTERS_KEYWORD|COUNTERS_STATE]->()
                DELETE r
                """,
                ids=id_batch,
            ).consume()

        for b in batches(effect_meta_rows):
            session.run(
                """
                UNWIND $rows AS row
                MATCH (e:Effect {id: row.id})
                SET e.summary = row.summary,
                    e.confidence = row.confidence,
                    e.distillationModel = row.model,
                    e.distillationVersion = row.version
                """,
                rows=b,
            ).consume()

        for b in batches(uses_mech_rows):
            session.run(
                """
                UNWIND $rows AS row
                MATCH (e:Effect {id: row.effectId}), (m:Mechanic {code: row.mechanic})
                CREATE (e)-[:USES_MECHANIC {
                    targetOwner: row.targetOwner,
                    targetType: row.targetType,
                    targetMaxLv: row.targetMaxLv,
                    targetMinLv: row.targetMinLv,
                    targetMaxHp: row.targetMaxHp,
                    magnitude: row.magnitude,
                    duration: row.duration,
                    isCost: row.isCost,
                    isOptional: row.isOptional
                }]->(m)
                """,
                rows=b,
            ).consume()

        for b in batches(produces_rows):
            session.run(
                """
                UNWIND $rows AS row
                MATCH (e:Effect {id: row.effectId}), (s:GameState {code: row.state})
                MERGE (e)-[r:PRODUCES_STATE]->(s)
                SET r.strength = row.strength
                """,
                rows=b,
            ).consume()

        for b in batches(requires_rows):
            session.run(
                """
                UNWIND $rows AS row
                MATCH (e:Effect {id: row.effectId}), (s:GameState {code: row.state})
                MERGE (e)-[r:REQUIRES_STATE]->(s)
                SET r.isHardCondition = row.isHardCondition
                """,
                rows=b,
            ).consume()

        for b in batches(grants_kw_rows):
            session.run(
                """
                UNWIND $rows AS row
                MATCH (e:Effect {id: row.effectId}), (k:Keyword {name: row.keyword})
                CREATE (e)-[:GRANTS_KEYWORD {
                    value: row.value,
                    targetOwner: row.targetOwner,
                    duration: row.duration
                }]->(k)
                """,
                rows=b,
            ).consume()

        for b in batches(counters_kw_rows):
            session.run(
                """
                UNWIND $rows AS row
                MATCH (e:Effect {id: row.effectId}), (k:Keyword {name: row.keyword})
                MERGE (e)-[r:COUNTERS_KEYWORD {mechanism: row.mechanism}]->(k)
                """,
                rows=b,
            ).consume()

        for b in batches(counters_state_rows):
            session.run(
                """
                UNWIND $rows AS row
                MATCH (e:Effect {id: row.effectId}), (s:GameState {code: row.state})
                MERGE (e)-[r:COUNTERS_STATE]->(s)
                """,
                rows=b,
            ).consume()

    logger.info(
        "Persisted %d distilled effects to Neo4j (%d USES_MECHANIC, %d PRODUCES_STATE, "
        "%d REQUIRES_STATE, %d GRANTS_KEYWORD, %d COUNTERS_KEYWORD).",
        len(records),
        len(uses_mech_rows),
        len(produces_rows),
        len(requires_rows),
        len(grants_kw_rows),
        len(counters_kw_rows),
    )


async def run_distillation_stage(
    settings: Settings,
    *,
    concurrency: int = 2,
    batch_size: int = 12,
    rpm: float = 12.0,
    card_codes_filter: set[str] | None = None,
    limit: int | None = None,
    write_neo4j: bool = True,
) -> DistillationStats:
    doc = EnrichedCatalogDocument.model_validate_json(
        settings.resolved_catalog_enriched_path.read_text(encoding="utf-8")
    )
    provider = create_llm_provider(settings)
    cache = DistillationCache(settings.resolved_distillation_cache_path)
    try:
        records, stats = await distill_catalog_effects(
            doc,
            provider,
            cache,
            concurrency=concurrency,
            batch_size=batch_size,
            rpm=rpm,
            card_codes_filter=card_codes_filter,
            limit=limit,
        )
        if write_neo4j and records:
            driver = GraphDatabase.driver(
                settings.neo4j_uri,
                auth=(settings.neo4j_user, settings.neo4j_password),
            )
            try:
                driver.verify_connectivity()
                write_distilled_effects_to_neo4j(driver, settings, records)
            finally:
                driver.close()
        return stats
    finally:
        cache.close()
        await provider.aclose()
