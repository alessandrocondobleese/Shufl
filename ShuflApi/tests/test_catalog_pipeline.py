"""Unit & regression tests for Stage 1 catalog parsing, normalization, CR 3-2-6-4 & iOS export."""

from __future__ import annotations

from pathlib import Path

from shufl_api.catalog.auditor import audit_enriched_catalog
from shufl_api.catalog.html_parser import parse_detail_html
from shufl_api.catalog.normalizer import (
    contains_word_boundary_phrase,
    match_link_cr_3_2_6_4,
    parse_link,
    parse_series,
    parse_types,
    parse_zones,
)
from shufl_api.catalog.service import build_enriched_catalog
from shufl_api.config import get_settings
from shufl_api.pipeline.schema_init import render_indexes_cypher, split_cypher_statements


def test_parse_series_canonicalization_and_multi_series() -> None:
    assert parse_series("-") == []
    assert parse_series(None) == []
    assert parse_series("Mobile Suit Gundam IRON-BLOODED ORPHANS") == [
        "Mobile Suit Gundam: Iron-Blooded Orphans"
    ]
    assert parse_series('Mobile Suit Gundam: Hathaway"s Flash') == [
        "Mobile Suit Gundam: Hathaway's Flash"
    ]
    assert parse_series("Mobile Suit Gundam UC") == ["Mobile Suit Gundam Unicorn"]
    assert parse_series("New Mobile Report Gundam Wing") == ["Mobile Suit Gundam Wing"]
    assert parse_series("Mobile Suit Gundam Mobile Suit Gundam GQuuuuuuX") == [
        "Mobile Suit Gundam",
        "Mobile Suit Gundam GQuuuuuuX",
    ]
    assert parse_series(
        "Mobile Suit Gundam SEED DESTINY Mobile Suit Gundam Wing: Endless Waltz "
        "Mobile Suit Gundam: Char's Counterattack"
    ) == [
        "Mobile Suit Gundam SEED DESTINY",
        "Mobile Suit Gundam Wing: Endless Waltz",
        "Mobile Suit Gundam: Char's Counterattack",
    ]


def test_cr_3_2_6_4_word_boundary_link_matching() -> None:
    # Exact match & subtitle match
    assert contains_word_boundary_phrase("Elan Ceres (Enhanced Person Number 4)", "Elan Ceres")
    # Substring Trap: Allelujah must NOT match Hallelujah
    assert not contains_word_boundary_phrase("Hallelujah Haptism", "Allelujah Haptism")
    assert not contains_word_boundary_phrase("Lowe Guele", "Guel")

    assert match_link_cr_3_2_6_4(
        unit_link_pilots=["Lowe Guele"],
        unit_link_traits=[],
        pilot_name="Lowe Guele",
        pilot_traits=["G Generation"],
    ) == ("pilot_name", "Lowe Guele")

    assert match_link_cr_3_2_6_4(
        unit_link_pilots=["Ali al-Saachez"],
        unit_link_traits=["Trinity"],
        pilot_name="Johann Trinity",
        pilot_traits=["CB", "Trinity"],
    ) == ("trait", "Trinity")


def test_dual_pilot_command_and_link_parsing() -> None:
    types = parse_types("COMMAND", "【Main】Draw 1.\n【Pilot】[Lowe Guele]")
    assert types == ["PILOT", "COMMAND"]

    # Pilot subtitle in parens must NEVER leak into link traits
    link = parse_link("[Amate Yuzuriha (Machu)] (Clan)", known_traits={"Clan", "Zeon"})
    assert link == {"pilots": ["Amate Yuzuriha (Machu)"], "traits": ["Clan"]}

    assert parse_zones("Space Earth") == ["Space", "Earth"]
    assert parse_zones("Earth") == ["Earth"]
    assert parse_zones("-") == []


def test_html_parser_preserves_source_title_and_br_newlines() -> None:
    sample_html = """
    <div class="cardDetailPageContent">
      <div class="cardNo">EB01-001</div>
      <div class="cardName">Gundam Astray Red Frame Custom (EX)</div>
      <div class="rarity">LR</div>
      <div class="cardImage"><img src="../images/cards/card/EB01-001.webp?123" /></div>
      <dl><dt>COST</dt><dd>5</dd><dt>Lv.</dt><dd>6</dd><dt>COLOR</dt><dd>Blue</dd>
          <dt>TYPE</dt><dd>UNIT</dd><dt>AP</dt><dd>5</dd><dt>HP</dt><dd>4</dd>
          <dt>Trait</dt><dd>(G Generation)</dd><dt>Zone</dt><dd>Space Earth</dd>
          <dt>Link</dt><dd>[Lowe Guele]</dd>
          <dt>Source Title</dt><dd>SD Gundam G Generation ETERNAL</dd>
          <dt>Where to get it</dt><dd>Eternal Nexus [EB01]</dd></dl>
      <div class="overview cardDataRow">
        <div class="dataTxt">【Deploy】Draw 1.<br>【Attack】Deal 1 damage.</div>
      </div>
    </div>
    """
    parsed = parse_detail_html(
        sample_html,
        "https://www.gundam-gcg.com/en/cards/detail.php?detailSearch=EB01-001",
        ["Eternal Nexus [EB01]"],
    )
    assert parsed["card_no"] == "EB01-001"
    assert parsed["source_title"] == "SD Gundam G Generation ETERNAL"
    assert parsed["where_to_get"] == "Eternal Nexus [EB01]"
    assert parsed["description"] == "【Deploy】Draw 1.\n【Attack】Deal 1 damage."
    assert parsed["image_link"] == "https://www.gundam-gcg.com/en/images/cards/card/EB01-001.webp?123"


def test_cypher_schema_files_parse_cleanly() -> None:
    settings = get_settings()
    c_stmts = split_cypher_statements((settings.schema_dir / "01_constraints.cypher").read_text())
    i_text = render_indexes_cypher(
        (settings.schema_dir / "02_indexes.cypher").read_text(), embedding_dimensions=1536
    )
    i_stmts = split_cypher_statements(i_text)
    assert len(c_stmts) >= 15
    assert len(i_stmts) >= 10
    assert "`vector.dimensions`: 1536" in i_text


def test_build_enriched_catalog_from_local_raw_cards(tmp_path: Path) -> None:
    settings = get_settings()
    raw_file = settings.resolved_raw_cards_path
    if not raw_file.exists():
        return

    out_json = tmp_path / "catalog_enriched.json"
    doc, _, report = build_enriched_catalog(raw_file, out_json)
    assert report.passed, f"Audit failed: {report.errors[:5]}"
    assert doc.total_cards == 1300
    assert doc.total_variants >= 1850

    # Verify rescued metadata: series, products, image_url, zones, content_hash
    by_code = {c.code: c for c in doc.cards}
    eb01_001 = by_code["EB01-001"]
    assert eb01_001.series == ["SD Gundam G Generation ETERNAL"]
    assert eb01_001.zones == ["Space", "Earth"]
    assert eb01_001.variants[0].image_url is not None
    assert "Eternal Nexus [EB01]" in eb01_001.variants[0].products
    assert len(eb01_001.content_hash) == 64

    # Verify strict iOS v1 projection contract
    v1_card = eb01_001.to_ios_v1()
    assert v1_card["code"] == "EB01-001"
    assert v1_card["setCode"] == "EB01"
    assert "series" not in v1_card  # v1 stays strictly compatible with Swift Codable

    # Verify dual Pilot+Command count
    duals = [c for c in doc.cards if "PILOT" in c.types and "COMMAND" in c.types]
    assert len(duals) == 77

    # Re-audit saved JSON directly
    re_audit = audit_enriched_catalog(out_json)
    assert re_audit.passed
