"""Stage 4b: Materialize deterministic `SYNERGIZES_WITH` and `COUNTERS` edges via Cypher."""

from __future__ import annotations

import logging
from dataclasses import dataclass

from neo4j import Driver, GraphDatabase

from shufl_api.config import Settings
from shufl_api.pipeline.schema_init import split_cypher_statements

logger = logging.getLogger("shufl_api.pipeline.derive")


@dataclass
class DerivedEdgeStats:
    synergizes_with_edges: int
    counters_edges: int
    synergies_by_kind: dict[str, int]
    counters_by_kind: dict[str, int]


def materialize_derived_edges(driver: Driver, settings: Settings) -> DerivedEdgeStats:
    cypher_path = settings.schema_dir / "03_derived_edges.cypher"
    stmts = split_cypher_statements(cypher_path.read_text(encoding="utf-8"))

    with driver.session(database=settings.neo4j_database) as session:
        for stmt in stmts:
            session.run(stmt).consume()

        syn_by_kind = {
            r["kind"]: int(r["cnt"])
            for r in session.run(
                "MATCH ()-[r:SYNERGIZES_WITH]->() RETURN r.kind AS kind, count(r) AS cnt"
            )
        }
        cnt_by_kind = {
            r["kind"]: int(r["cnt"])
            for r in session.run(
                "MATCH ()-[r:COUNTERS]->() RETURN r.kind AS kind, count(r) AS cnt"
            )
        }

    stats = DerivedEdgeStats(
        synergizes_with_edges=sum(syn_by_kind.values()),
        counters_edges=sum(cnt_by_kind.values()),
        synergies_by_kind=syn_by_kind,
        counters_by_kind=cnt_by_kind,
    )
    logger.info(
        "Derived edges materialized: %d SYNERGIZES_WITH (%s), %d COUNTERS (%s)",
        stats.synergizes_with_edges,
        stats.synergies_by_kind,
        stats.counters_edges,
        stats.counters_by_kind,
    )
    return stats


def run_materialize_stage(settings: Settings) -> DerivedEdgeStats:
    driver = GraphDatabase.driver(
        settings.neo4j_uri,
        auth=(settings.neo4j_user, settings.neo4j_password),
    )
    try:
        driver.verify_connectivity()
        return materialize_derived_edges(driver, settings)
    finally:
        driver.close()
