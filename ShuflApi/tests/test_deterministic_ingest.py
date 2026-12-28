"""Tests for Stage 2 deterministic Neo4j graph payload, effect preprocessing & Gundam TCG rules."""

from __future__ import annotations

from shufl_api.catalog.models import EnrichedCatalogDocument
from shufl_api.config import get_settings
from shufl_api.pipeline.effect_preprocess import (
    parse_trigger,
    preprocess_card_effects,
)
from shufl_api.pipeline.ingest_deterministic import build_deterministic_graph_payload


def test_parse_all_conditional_and_development_triggers() -> None:
    dev = parse_trigger("Deploy Development 2")
    assert dev.base_name == "Deploy"
    assert dev.development_cost == 2
    assert not dev.is_conditional_pair_trigger

    pair_color = parse_trigger("When Paired Purple Pilot")
    assert pair_color.base_name == "When Paired"
    assert pair_color.required_pilot_color == "Purple"
    assert pair_color.is_conditional_pair_trigger

    pair_multi_trait = parse_trigger("When Paired (Cyber-Newtype)/(Newtype) Pilot")
    assert pair_multi_trait.base_name == "When Paired"
    assert pair_multi_trait.required_pilot_traits == ("Cyber-Newtype", "Newtype")
    assert pair_multi_trait.is_conditional_pair_trigger

    pair_lv_hi = parse_trigger("When Paired Lv.4 or Higher Pilot")
    assert pair_lv_hi.required_pilot_min_lv == 4
    assert pair_lv_hi.required_pilot_max_lv is None

    pair_lv_lo = parse_trigger("During Pair Lv.3 or Lower Pilot")
    assert pair_lv_lo.base_name == "During Pair"
    assert pair_lv_lo.required_pilot_max_lv == 3


def test_deterministic_graph_payload_on_full_catalog() -> None:
    settings = get_settings()
    cat_path = settings.resolved_catalog_enriched_path
    if not cat_path.exists():
        return

    doc = EnrichedCatalogDocument.model_validate_json(cat_path.read_text(encoding="utf-8"))
    payload = build_deterministic_graph_payload(doc)

    # Core entity counts
    assert len(payload.cards) == 1300
    assert len(payload.variants) == 2219
    assert len(payload.sets) == 28
    assert len(payload.cards_by_label["Unit"]) == 679
    assert len(payload.cards_by_label["Pilot"]) == 225  # 148 pure + 77 dual
    assert len(payload.cards_by_label["Command"]) == 178  # 101 pure + 77 dual
    assert len(payload.cards_by_label["Base"]) == 82

    # Rescued Series should be clean (no Bandai typo duplicates or "-")
    series_names = {s["name"] for s in payload.series}
    assert "-" not in series_names
    assert 'Mobile Suit Gundam: Hathaway"s Flash' not in series_names
    assert "Mobile Suit Gundam IRON-BLOODED ORPHANS" not in series_names
    assert "Mobile Suit Gundam: Iron-Blooded Orphans" in series_names
    assert "Mobile Suit Gundam: Hathaway's Flash" in series_names
    assert "Mobile Suit Gundam Unicorn" in series_names
    assert len(series_names) == 23

    # Products rescued
    assert len(payload.products) >= 120

    # Effect preprocessing invariants: 0 stray ■ continuation lines, 0 pure reminder-text effects
    for eff in payload.effects:
        assert not eff["rawDescription"].startswith("■"), f"Unmerged ■ in {eff['id']}"
        assert not (
            eff["rawDescription"].startswith("(") and eff["rawDescription"].endswith(")")
        ), f"Reminder text leaked into {eff['id']}"

    # Verify Development effect merge specifically on EB01-008
    by_code = {c.code: c for c in doc.cards}
    eb01_008_effs = preprocess_card_effects(by_code["EB01-008"])
    assert len(eb01_008_effs) == 1
    assert "■Choose 1 friendly Unit. It recovers 2 HP." in eb01_008_effs[0].raw_description
    assert eb01_008_effs[0].triggers[0].base_name == "Deploy"
    assert eb01_008_effs[0].triggers[0].development_cost == 1

    # Verify CR 3-2-6-4 Links include dual Pilot+Command (EB01-001 <-> EB01-076 Lowe Guele)
    link_pairs = {(e["unitCode"], e["pilotCode"]): e for e in payload.can_link_edges}
    assert ("EB01-001", "EB01-076") in link_pairs
    assert link_pairs[("EB01-001", "EB01-076")]["matchType"] == "pilot_name"
    assert link_pairs[("EB01-001", "EB01-076")]["sameColor"] is True

    # Verify conditional Pair trigger edges were computed
    assert len(payload.can_trigger_pair_edges) > 100
    assert len(payload.can_link_edges) > 1000
