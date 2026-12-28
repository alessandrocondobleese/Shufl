"""Stage 5: Neo4j graph integrity audit & Golden Set quality verification."""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from neo4j import Driver, GraphDatabase

from shufl_api.config import Settings

logger = logging.getLogger("shufl_api.pipeline.audit_graph")


@dataclass
class GraphAuditReport:
    passed: bool
    node_counts: dict[str, int] = field(default_factory=dict)
    edge_counts: dict[str, int] = field(default_factory=dict)
    distilled_effect_coverage: float = 0.0
    card_embedding_coverage: float = 0.0
    effect_embedding_coverage: float = 0.0
    golden_set_passed: int = 0
    golden_set_total: int = 0
    golden_set_failures: list[str] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)


def audit_neo4j_graph(
    driver: Driver,
    settings: Settings,
    *,
    golden_set_path: Path | None = None,
) -> GraphAuditReport:
    errors: list[str] = []
    with driver.session(database=settings.neo4j_database) as session:
        node_counts = {
            r["label"]: int(r["cnt"])
            for r in session.run(
                """
                MATCH (n)
                UNWIND labels(n) AS label
                RETURN label, count(*) AS cnt
                ORDER BY cnt DESC
                """
            )
        }
        edge_counts = {
            r["rel"]: int(r["cnt"])
            for r in session.run(
                """
                MATCH ()-[r]->()
                RETURN type(r) AS rel, count(*) AS cnt
                ORDER BY cnt DESC
                """
            )
        }

        cov_row = session.run(
            """
            MATCH (c:Card)
            WITH count(c) AS totalCards,
                 count(CASE WHEN c.embedding IS NOT NULL THEN 1 END) AS embCards
            MATCH (e:Effect)
            RETURN totalCards,
                   embCards,
                   count(e) AS totalEffects,
                   count(CASE WHEN e.distillationVersion IS NOT NULL THEN 1 END) AS distEffects,
                   count(CASE WHEN e.embedding IS NOT NULL THEN 1 END) AS embEffects
            """
        ).single()

        total_cards = int(cov_row["totalCards"]) if cov_row else 0
        emb_cards = int(cov_row["embCards"]) if cov_row else 0
        total_effects = int(cov_row["totalEffects"]) if cov_row else 0
        dist_effects = int(cov_row["distEffects"]) if cov_row else 0
        emb_effects = int(cov_row["embEffects"]) if cov_row else 0

        if total_cards == 0:
            errors.append("No :Card nodes found in Neo4j.")

        orphan_effects = session.run(
            "MATCH (e:Effect) WHERE NOT (:Card)-[:HAS_EFFECT]->(e) RETURN count(e) AS cnt"
        ).single()["cnt"]
        if orphan_effects:
            errors.append(f"Found {orphan_effects} orphan :Effect nodes.")

        # Golden set verification (when effects have been distilled)
        g_path = golden_set_path or settings.resolved_golden_set_path
        golden_passed = 0
        golden_total = 0
        golden_failures: list[str] = []

        if g_path.exists() and dist_effects > 0:
            golden_doc: dict[str, Any] = json.loads(g_path.read_text(encoding="utf-8"))
            cases = golden_doc.get("cases") or []
            golden_total = len(cases)
            for case in cases:
                code = case["card_code"]
                row = session.run(
                    """
                    MATCH (c:Card {code: $code})
                    OPTIONAL MATCH (c)-[:HAS_EFFECT]->(e:Effect)
                    OPTIONAL MATCH (e)-[:USES_MECHANIC]->(m:Mechanic)
                    OPTIONAL MATCH (e)-[:PRODUCES_STATE]->(ps:GameState)
                    OPTIONAL MATCH (e)-[:REQUIRES_STATE]->(rs:GameState)
                    OPTIONAL MATCH (e)-[:GRANTS_KEYWORD]->(gk:Keyword)
                    OPTIONAL MATCH (e)-[:COUNTERS_KEYWORD]->(ck:Keyword)
                    RETURN collect(DISTINCT m.code) AS mechanics,
                           collect(DISTINCT ps.code) AS produces,
                           collect(DISTINCT rs.code) AS requires,
                           collect(DISTINCT gk.name) AS grants_kw,
                           collect(DISTINCT ck.name) AS counters_kw
                    """,
                    code=code,
                ).single()
                if not row:
                    golden_failures.append(f"{code}: card not found in Neo4j")
                    continue

                card_issues: list[str] = []
                for field_key, col_name in [
                    ("expected_mechanics", "mechanics"),
                    ("expected_produces_states", "produces"),
                    ("expected_requires_states", "requires"),
                    ("expected_grants_keywords", "grants_kw"),
                    ("expected_counters_keywords", "counters_kw"),
                ]:
                    expected = set(case.get(field_key) or [])
                    actual = set(row[col_name] or [])
                    missing = sorted(expected - actual)
                    if missing:
                        card_issues.append(f"{col_name} missing {missing} (got {sorted(actual)})")

                if card_issues:
                    golden_failures.append(f"{code} ({case['name']}): " + "; ".join(card_issues))
                else:
                    golden_passed += 1

    report = GraphAuditReport(
        passed=len(errors) == 0,
        node_counts=node_counts,
        edge_counts=edge_counts,
        distilled_effect_coverage=round(dist_effects / max(total_effects, 1), 4),
        card_embedding_coverage=round(emb_cards / max(total_cards, 1), 4),
        effect_embedding_coverage=round(emb_effects / max(total_effects, 1), 4),
        golden_set_passed=golden_passed,
        golden_set_total=golden_total,
        golden_set_failures=golden_failures,
        errors=errors,
    )
    logger.info(
        "Graph Audit: cards=%d effects=%d distilled=%.1f%% card_emb=%.1f%% eff_emb=%.1f%% "
        "golden=%d/%d errors=%d",
        total_cards,
        total_effects,
        report.distilled_effect_coverage * 100,
        report.card_embedding_coverage * 100,
        report.effect_embedding_coverage * 100,
        golden_passed,
        golden_total,
        len(errors),
    )
    return report


def run_graph_audit(settings: Settings) -> GraphAuditReport:
    driver = GraphDatabase.driver(
        settings.neo4j_uri,
        auth=(settings.neo4j_user, settings.neo4j_password),
    )
    try:
        driver.verify_connectivity()
        return audit_neo4j_graph(driver, settings)
    finally:
        driver.close()
