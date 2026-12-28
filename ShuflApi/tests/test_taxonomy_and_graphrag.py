"""Unit tests for closed taxonomy, SQLite cache, Cypher read-only guard, golden set & synthesizer."""

from __future__ import annotations

import json
from pathlib import Path
from typing import TypeVar

import pytest
from pydantic import BaseModel, ValidationError

from shufl_api.catalog.models import EnrichedCatalogDocument
from shufl_api.config import get_settings
from shufl_api.graphrag.cypher_guard import CypherGuardError, validate_readonly_cypher
from shufl_api.graphrag.retriever import QueryPlan, RetrievedContext
from shufl_api.graphrag.synthesizer import synthesize_answer
from shufl_api.pipeline.distill_cache import DistillationCache
from shufl_api.pipeline.distill_effects import DISTILLATION_PROMPT_VERSION, distill_catalog_effects
from shufl_api.pipeline.schema_init import split_cypher_statements
from shufl_api.taxonomy.gundam_tcg import (
    DistilledEffectSchema,
    GameStateCode,
    KeywordCounter,
    KeywordName,
    MechanicApplication,
    MechanicCode,
    StateLink,
    StateRequirement,
)

T = TypeVar("T", bound=BaseModel)


class _FakeLLMProvider:
    def __init__(self, reply_text: str = "") -> None:
        self.calls = 0
        self._reply_text = reply_text

    @property
    def model_name(self) -> str:
        return "fake/test-model"

    async def generate_text(
        self, *, system_prompt: str, user_prompt: str, temperature: float = 0.2
    ) -> str:
        _ = (system_prompt, user_prompt, temperature)
        self.calls += 1
        return self._reply_text

    async def generate_structured(
        self, *, system_prompt: str, user_prompt: str, schema: type[T], temperature: float = 0.0
    ) -> T:
        _ = (system_prompt, user_prompt, temperature)
        self.calls += 1
        return schema.model_validate(
            {
                "items": [
                    {
                        "effect_id": "EB01-002#e0",
                        "result": {
                            "summary": "Rests enemy Units.",
                            "confidence": "high",
                            "mechanics": [
                                {"mechanic": "REST_UNIT", "target_owner": "enemy", "target_type": "Unit"}
                            ],
                            "produces_states": [{"state": "ENEMY_RESTED", "strength": 3}],
                            "requires_states": [],
                            "grants_keywords": [],
                            "counters_keywords": [],
                            "counters_states": [],
                        },
                    },
                    {
                        "effect_id": "EB01-002#e1",
                        "result": {
                            "summary": "Sets itself active when 3+ rested Units are in play.",
                            "confidence": "high",
                            "mechanics": [
                                {"mechanic": "SET_ACTIVE", "target_owner": "self", "target_type": "Unit"}
                            ],
                            "produces_states": [],
                            "requires_states": [
                                {"state": "MULTIPLE_RESTED_BOARD", "is_hard_condition": True}
                            ],
                            "grants_keywords": [],
                            "counters_keywords": [],
                            "counters_states": [],
                        },
                    },
                ]
            }
        )

    async def aclose(self) -> None:
        return None


def test_taxonomy_rejects_unknown_mechanics_or_states() -> None:
    valid = DistilledEffectSchema(
        summary="Bounce enemy Unit with Repair to hand.",
        confidence="high",
        mechanics=[MechanicApplication(mechanic=MechanicCode.BOUNCE_TO_HAND, target_owner="enemy", target_type="Unit")],
        produces_states=[StateLink(state=GameStateCode.ENEMY_RESTED, strength=2)],
        requires_states=[StateRequirement(state=GameStateCode.UNIT_PAIRED)],
        counters_keywords=[KeywordCounter(keyword=KeywordName.REPAIR, mechanism="bounce")],
    )
    assert valid.mechanics[0].mechanic == MechanicCode.BOUNCE_TO_HAND

    with pytest.raises(ValidationError):
        DistilledEffectSchema.model_validate(
            {
                "summary": "Invalid mechanic test",
                "mechanics": [{"mechanic": "INVENTED_MECHANIC"}],
            }
        )

    with pytest.raises(ValidationError):
        DistilledEffectSchema.model_validate(
            {
                "summary": "Invalid state test",
                "produces_states": [{"state": "MADE_UP_STATE", "strength": 2}],
            }
        )


def test_golden_set_uses_valid_codes_and_taxonomy() -> None:
    settings = get_settings()
    golden = json.loads(settings.resolved_golden_set_path.read_text(encoding="utf-8"))
    cases = golden["cases"]
    assert len(cases) >= 25

    valid_mechs = {m.value for m in MechanicCode}
    valid_states = {s.value for s in GameStateCode}
    valid_kws = {k.value for k in KeywordName}

    cat_codes: set[str] = set()
    if settings.resolved_catalog_enriched_path.exists():
        doc = EnrichedCatalogDocument.model_validate_json(
            settings.resolved_catalog_enriched_path.read_text(encoding="utf-8")
        )
        cat_codes = {c.code for c in doc.cards}

    for case in cases:
        if cat_codes:
            assert case["card_code"] in cat_codes, f"Unknown golden card {case['card_code']}"
        for m in case.get("expected_mechanics") or []:
            assert m in valid_mechs
        for s in (case.get("expected_produces_states") or []) + (case.get("expected_requires_states") or []):
            assert s in valid_states
        for kw in (case.get("expected_grants_keywords") or []) + (case.get("expected_counters_keywords") or []):
            assert kw in valid_kws


def test_cypher_guard_blocks_writes_and_enforces_limit() -> None:
    safe = validate_readonly_cypher("MATCH (c:Card) RETURN c.code, c.name", max_limit=15)
    assert safe.endswith("LIMIT 15")

    capped = validate_readonly_cypher("MATCH (c:Card) RETURN c.code LIMIT 500", max_limit=20)
    assert "LIMIT 20" in capped

    for bad in [
        "CREATE (n:Card {code: 'X'}) RETURN n",
        "MATCH (c:Card) DELETE c RETURN count(c)",
        "MATCH (c:Card) SET c.cost = 0 RETURN c",
        "CALL dbms.procedures() YIELD name RETURN name",
        "MATCH (c:Card) RETURN c; MATCH (x) DETACH DELETE x",
    ]:
        with pytest.raises(CypherGuardError):
            validate_readonly_cypher(bad)


def test_derived_edges_cypher_parses_cleanly() -> None:
    settings = get_settings()
    stmts = split_cypher_statements((settings.schema_dir / "03_derived_edges.cypher").read_text())
    assert len(stmts) == 9


async def test_distillation_cache_prevents_duplicate_llm_calls(tmp_path: Path) -> None:
    settings = get_settings()
    if not settings.resolved_catalog_enriched_path.exists():
        return
    doc = EnrichedCatalogDocument.model_validate_json(
        settings.resolved_catalog_enriched_path.read_text(encoding="utf-8")
    )
    cache = DistillationCache(tmp_path / "cache.sqlite")
    llm = _FakeLLMProvider()
    try:
        recs1, stats1 = await distill_catalog_effects(
            doc, llm, cache, concurrency=2, card_codes_filter={"EB01-002"}
        )
        assert len(recs1) == 2
        assert stats1.llm_calls == 1
        assert stats1.llm_effects_distilled == 2
        assert stats1.cache_hits == 0
        assert cache.count(DISTILLATION_PROMPT_VERSION) == 2

        # Second run must hit SQLite cache 100% with 0 new LLM calls
        recs2, stats2 = await distill_catalog_effects(
            doc, llm, cache, concurrency=2, card_codes_filter={"EB01-002"}
        )
        assert len(recs2) == 2
        assert stats2.llm_calls == 0
        assert stats2.cache_hits == 2
        assert llm.calls == 1
    finally:
        cache.close()


async def test_synthesizer_verifies_citations_and_flags_hallucinations() -> None:
    ctx = RetrievedContext(
        plan=QueryPlan(language="es", intent="synergy"),
        anchored_cards=[{"code": "EB01-002", "name": "Hi-Nu Gundam (EX)"}],
        graph_synergies=[
            {
                "sourceCode": "EB01-009",
                "sourceName": "Gundam Full Armor (Thunderbolt) (EX)",
                "targetCode": "EB01-002",
                "targetName": "Hi-Nu Gundam (EX)",
                "kind": "state_enabler",
                "via": "ENEMY_RESTED",
                "score": 3.24,
                "reason": "Produces ENEMY_RESTED",
            }
        ],
    )
    llm = _FakeLLMProvider(
        reply_text=(
            "Puedes combinar [EB01-009] Gundam Full Armor (Thunderbolt) (EX) con "
            "[EB01-002] Hi-Nu Gundam (EX). Evita [XX99-999] Fake Card."
        )
    )
    ans = await synthesize_answer(question="Combos para Hi-Nu", context=ctx, llm=llm)
    assert ans.language == "es"
    assert [c["code"] for c in ans.citations] == ["EB01-009", "EB01-002"]
    assert ans.unverified_codes == ["XX99-999"]
