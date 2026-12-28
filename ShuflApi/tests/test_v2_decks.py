"""Unit tests for Layer v2 DeckListCodec parity, legality validator & v2 Cypher schema."""

from __future__ import annotations

from shufl_api.catalog.models import EnrichedCatalogDocument
from shufl_api.config import get_settings
from shufl_api.decks.codec import (
    ResolvedEntry,
    canonical_main_deck_signature,
    deck_signature_sha256,
    parse_decklist_text,
)
from shufl_api.decks.validator import validate_deck_entries
from shufl_api.pipeline.schema_init import split_cypher_statements


def _load_local_card_index() -> dict[str, dict[str, object]]:
    settings = get_settings()
    doc = EnrichedCatalogDocument.model_validate_json(
        settings.resolved_catalog_enriched_path.read_text(encoding="utf-8")
    )
    return {
        c.code: {
            "code": c.code,
            "name": c.name,
            "section": c.section,
            "color": c.color,
            "cost": c.cost,
            "level": c.level,
            "types": c.types,
            "hasBurst": c.has_burst,
        }
        for c in doc.cards
    }


def test_v2_schema_cypher_parses_cleanly() -> None:
    settings = get_settings()
    stmts = split_cypher_statements(
        (settings.schema_dir / "04_v2_constraints_indexes.cypher").read_text(encoding="utf-8")
    )
    assert len(stmts) == 14


def test_decklist_codec_parity_with_ios() -> None:
    card_index = _load_local_card_index()
    raw = """
    // Blue G Generation Control
    // Main Deck (12)
    4 EB01-001 Gundam Astray Red Frame Custom (EX)
    4x EB01-002_p1 Hi-Nu Gundam (EX)
    EB01-076+ x4
    Resource Deck:
    10 R-001 Resource
    INVALID LINE HERE
    """
    parsed = parse_decklist_text(raw, card_index)
    assert parsed.suggested_name == "Blue G Generation Control"
    assert parsed.unknown_lines == ["INVALID LINE HERE"]
    by_code = {(e.section, e.code): e.quantity for e in parsed.entries}
    assert by_code[("main", "EB01-001")] == 4
    assert by_code[("main", "EB01-002")] == 4
    assert by_code[("main", "EB01-076")] == 4
    assert by_code[("resource", "R-001")] == 10

    sig = canonical_main_deck_signature(parsed.entries)
    assert sig == "EB01-001:4|EB01-002:4|EB01-076:4"
    assert len(deck_signature_sha256(sig)) == 64


def test_deck_validator_enforces_official_gundam_tcg_rules() -> None:
    card_index = _load_local_card_index()

    # Build a legal 50-card Blue/White deck (12x4 + 1x2 = 50) + 10 Resources
    blue_cards = [
        c["code"]
        for c in card_index.values()
        if c["section"] == "main" and c["color"] == "Blue"
    ][:8]
    white_cards = [
        c["code"]
        for c in card_index.values()
        if c["section"] == "main" and c["color"] == "White"
    ][:5]
    entries = [ResolvedEntry(code=str(code), quantity=4, section="main") for code in blue_cards]
    entries.extend(
        ResolvedEntry(code=str(code), quantity=4, section="main") for code in white_cards[:4]
    )
    entries.append(ResolvedEntry(code=str(white_cards[4]), quantity=2, section="main"))
    entries.append(ResolvedEntry(code="R-001", quantity=10, section="resource"))

    res = validate_deck_entries(entries, card_index)
    assert res.is_legal, res.errors
    assert res.metrics is not None
    assert res.metrics.main_count == 50
    assert res.metrics.resource_count == 10
    assert res.metrics.colors == ["Blue", "White"]

    # Illegal: 3 colors + >4 copies + wrong resource count
    green_card = next(
        str(c["code"])
        for c in card_index.values()
        if c["section"] == "main" and c["color"] == "Green"
    )
    bad_entries = [
        *entries[:-2],
        ResolvedEntry(code=str(white_cards[4]), quantity=5, section="main"),
        ResolvedEntry(code=green_card, quantity=2, section="main"),
        ResolvedEntry(code="R-001", quantity=6, section="resource"),
    ]
    bad_res = validate_deck_entries(bad_entries, card_index)
    assert not bad_res.is_legal
    assert len(bad_res.errors) == 4  # size != 50, >4 copies, >2 colors, resources != 0/10
