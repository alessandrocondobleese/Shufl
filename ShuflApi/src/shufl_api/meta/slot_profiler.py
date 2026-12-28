"""Core vs. Staple vs. Flex vs. Tech Slot Profiler (`SLOT_PROFILE`) per `:Archetype`."""

from __future__ import annotations

import logging
from dataclasses import dataclass

from neo4j import Driver

logger = logging.getLogger("shufl_api.meta.slot_profiler")


def classify_slot_type(inclusion_rate: float) -> str | None:
    if inclusion_rate >= 0.85:
        return "core"
    if inclusion_rate >= 0.55:
        return "staple"
    if inclusion_rate >= 0.25:
        return "flex"
    if inclusion_rate >= 0.05:
        return "tech"
    return None


@dataclass
class SlotProfileStats:
    format_code: str
    archetypes_profiled: int
    slot_edges_written: int


def recompute_archetype_slot_profiles(
    driver: Driver,
    database: str,
    *,
    format_code: str = "STANDARD",
) -> SlotProfileStats:
    """Compute inclusionRate, avgCopies, metaShare & Core/Staple/Flex/Tech `SLOT_PROFILE` edges."""
    fmt = format_code.strip().upper()

    with driver.session(database=database) as session:
        # Clear previous SLOT_PROFILE edges for archetypes in this format
        session.run(
            """
            MATCH (a:Archetype {formatCode: $fmt})-[r:SLOT_PROFILE]->()
            DELETE r
            """,
            fmt=fmt,
        ).consume()

        # Total weighted decks in format for metaShare calculation
        tot_row = session.run(
            """
            MATCH (dl:DeckList)-[:CLASSIFIED_AS]->(a:Archetype {formatCode: $fmt})
            WHERE dl.isLegal = true AND coalesce(dl.shareForMeta, false) = true
            RETURN sum(coalesce(dl.deckCount, 1)) AS totalDecks
            """,
            fmt=fmt,
        ).single()
        total_decks = float(tot_row["totalDecks"] or 0) if tot_row else 0.0

        arch_rows = [
            dict(r)
            for r in session.run(
                """
                MATCH (dl:DeckList)-[:CLASSIFIED_AS]->(a:Archetype {formatCode: $fmt})
                WHERE dl.isLegal = true AND coalesce(dl.shareForMeta, false) = true
                WITH a, collect(dl) AS dls, sum(coalesce(dl.deckCount, 1)) AS archDecks
                RETURN a.slug AS slug, size(dls) AS listCount, archDecks
                """,
                fmt=fmt,
            )
        ]

        total_edges = 0
        for arow in arch_rows:
            slug = arow["slug"]
            list_count = int(arow["listCount"])
            arch_decks = float(arow["archDecks"] or 0)
            meta_share = round(arch_decks / total_decks, 4) if total_decks > 0 else 0.0

            card_stats = [
                dict(r)
                for r in session.run(
                    """
                    MATCH (dl:DeckList)-[:CLASSIFIED_AS]->(a:Archetype {slug: $slug})
                    WHERE dl.isLegal = true AND coalesce(dl.shareForMeta, false) = true
                    MATCH (dl)-[c:CONTAINS {section: 'main'}]->(card:Card)
                    WITH card.code AS code,
                         count(DISTINCT dl) AS inLists,
                         avg(toFloat(c.qty)) AS avgCopies
                    RETURN code, inLists, avgCopies
                    """,
                    slug=slug,
                )
            ]

            slot_rows = []
            for cs in card_stats:
                inc_rate = float(cs["inLists"]) / max(list_count, 1)
                slot_type = classify_slot_type(inc_rate)
                if slot_type is None:
                    continue
                slot_rows.append(
                    {
                        "code": cs["code"],
                        "slotType": slot_type,
                        "inclusionRate": round(inc_rate, 4),
                        "avgCopies": round(float(cs["avgCopies"]), 2),
                        "deckListCount": int(cs["inLists"]),
                    }
                )

            session.run(
                """
                MATCH (a:Archetype {slug: $slug})
                SET a.deckListCount = $listCount,
                    a.metaShare = $metaShare,
                    a.updatedAt = datetime()
                WITH a
                UNWIND $rows AS row
                MATCH (c:Card {code: row.code})
                MERGE (a)-[r:SLOT_PROFILE]->(c)
                SET r.slotType = row.slotType,
                    r.inclusionRate = row.inclusionRate,
                    r.avgCopies = row.avgCopies,
                    r.deckListCount = row.deckListCount
                """,
                slug=slug,
                listCount=list_count,
                metaShare=meta_share,
                rows=slot_rows,
            ).consume()
            total_edges += len(slot_rows)

    logger.info(
        "Slot profiles recomputed for format=%s: %d archetypes, %d SLOT_PROFILE edges",
        fmt,
        len(arch_rows),
        total_edges,
    )
    return SlotProfileStats(
        format_code=fmt,
        archetypes_profiled=len(arch_rows),
        slot_edges_written=total_edges,
    )
