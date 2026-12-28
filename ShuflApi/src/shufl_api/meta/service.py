"""Unified Meta Recompute Orchestrator (Co-occurrence PMI -> GDS Leiden -> Slot Profiles)."""

from __future__ import annotations

from dataclasses import asdict
from typing import Any

from neo4j import Driver, GraphDatabase

from shufl_api.config import Settings
from shufl_api.meta.archetype_clustering import cluster_archetypes_with_gds
from shufl_api.meta.cooccurrence import recompute_cooccurrence
from shufl_api.meta.slot_profiler import recompute_archetype_slot_profiles


def recompute_meta_for_format(
    driver: Driver,
    database: str,
    *,
    format_code: str = "STANDARD",
    min_support_decks: int = 2,
    min_npmi: float = 0.05,
    similarity_cutoff: float = 0.25,
) -> dict[str, Any]:
    cooc = recompute_cooccurrence(
        driver,
        database,
        format_code=format_code,
        min_support_decks=min_support_decks,
        min_npmi=min_npmi,
    )
    clusters = cluster_archetypes_with_gds(
        driver,
        database,
        format_code=format_code,
        similarity_cutoff=similarity_cutoff,
    )
    slots = recompute_archetype_slot_profiles(
        driver,
        database,
        format_code=format_code,
    )
    return {
        "format_code": format_code.strip().upper(),
        "cooccurrence": asdict(cooc),
        "clustering": asdict(clusters),
        "slot_profiles": asdict(slots),
    }


def run_recompute_meta_from_settings(
    settings: Settings,
    *,
    format_code: str = "STANDARD",
    min_support_decks: int = 2,
) -> dict[str, Any]:
    driver = GraphDatabase.driver(
        settings.neo4j_uri,
        auth=(settings.neo4j_user, settings.neo4j_password),
    )
    try:
        driver.verify_connectivity()
        return recompute_meta_for_format(
            driver,
            settings.neo4j_database,
            format_code=format_code,
            min_support_decks=min_support_decks,
        )
    finally:
        driver.close()
