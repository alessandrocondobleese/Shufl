"""Statistical card co-occurrence (`CO_OCCURS_WITH`) with PMI, NPMI, Lift & weighted support."""

from __future__ import annotations

import logging
import math
from dataclasses import dataclass
from typing import Any

from neo4j import Driver

logger = logging.getLogger("shufl_api.meta.cooccurrence")


@dataclass
class CooccurrenceStats:
    format_code: str
    eligible_deck_lists: int
    pairs_materialized: int


def compute_cooccurrence_pairs(
    deck_records: list[dict[str, Any]],
    *,
    min_support_decks: int = 2,
    min_npmi: float = 0.05,
) -> list[dict[str, Any]]:
    """
    Pure statistical calculation of PMI, NPMI, Lift & Support across weighted legal decklists.
    Each record: `{"weight": float, "cards": {cardCode: qty}}`.
    """
    if not deck_records:
        return []

    total_weight = sum(float(r["weight"]) for r in deck_records)
    if total_weight <= 0:
        return []

    card_weight: dict[str, float] = {}
    pair_weight: dict[tuple[str, str], float] = {}
    pair_count: dict[tuple[str, str], int] = {}
    pair_qty_a: dict[tuple[str, str], int] = {}
    pair_qty_b: dict[tuple[str, str], int] = {}

    for rec in deck_records:
        w = float(rec["weight"])
        cards_map: dict[str, int] = rec["cards"]
        codes = sorted(cards_map.keys())
        for code in codes:
            card_weight[code] = card_weight.get(code, 0.0) + w
        n = len(codes)
        for i in range(n):
            a = codes[i]
            qa = cards_map[a]
            for j in range(i + 1, n):
                b = codes[j]
                key = (a, b)
                pair_weight[key] = pair_weight.get(key, 0.0) + w
                pair_count[key] = pair_count.get(key, 0) + 1
                pair_qty_a[key] = pair_qty_a.get(key, 0) + qa
                pair_qty_b[key] = pair_qty_b.get(key, 0) + cards_map[b]

    edges: list[dict[str, Any]] = []
    for (a, b), co_cnt in pair_count.items():
        if co_cnt < min_support_decks:
            continue
        p_ab = pair_weight[(a, b)] / total_weight
        p_a = card_weight[a] / total_weight
        p_b = card_weight[b] / total_weight
        if p_ab <= 0 or p_a <= 0 or p_b <= 0:
            continue

        lift = p_ab / (p_a * p_b)
        pmi = math.log2(lift)
        denom = -math.log2(p_ab)
        npmi = (pmi / denom) if denom > 1e-9 else (1.0 if pmi >= 0 else -1.0)

        if npmi < min_npmi:
            continue

        edges.append(
            {
                "codeA": a,
                "codeB": b,
                "coDeckCount": co_cnt,
                "supportRate": round(p_ab, 4),
                "lift": round(lift, 4),
                "pmi": round(pmi, 4),
                "npmi": round(npmi, 4),
                "avgQtyA": round(pair_qty_a[(a, b)] / co_cnt, 2),
                "avgQtyB": round(pair_qty_b[(a, b)] / co_cnt, 2),
            }
        )

    edges.sort(key=lambda e: (-e["npmi"], -e["supportRate"], e["codeA"], e["codeB"]))
    return edges


def recompute_cooccurrence(
    driver: Driver,
    database: str,
    *,
    format_code: str = "STANDARD",
    min_support_decks: int = 2,
    min_npmi: float = 0.05,
) -> CooccurrenceStats:
    """Compute and materialize `(:Card)-[:CO_OCCURS_WITH {format, ...}]->(:Card)` in Neo4j."""
    fmt = format_code.strip().upper()
    with driver.session(database=database) as session:
        rows = [
            dict(r)
            for r in session.run(
                """
                MATCH (dl:DeckList)-[c:CONTAINS {section: 'main'}]->(card:Card)
                WHERE dl.formatCode = $fmt
                  AND dl.isLegal = true
                  AND coalesce(dl.shareForMeta, false) = true
                WITH dl,
                     (coalesce(dl.deckCount, 1) + 0.5 * coalesce(dl.topCutCount, 0)) AS weight,
                     collect({code: card.code, qty: c.qty}) AS entries
                RETURN dl.signature AS signature, weight, entries
                """,
                fmt=fmt,
            )
        ]

    deck_records = [
        {
            "weight": float(r["weight"]),
            "cards": {e["code"]: int(e["qty"]) for e in r["entries"]},
        }
        for r in rows
    ]
    edges = compute_cooccurrence_pairs(
        deck_records,
        min_support_decks=min_support_decks,
        min_npmi=min_npmi,
    )

    with driver.session(database=database) as session:
        session.run(
            "MATCH ()-[r:CO_OCCURS_WITH {format: $fmt}]->() DELETE r",
            fmt=fmt,
        ).consume()

        for start in range(0, len(edges), 500):
            batch = edges[start : start + 500]
            session.run(
                """
                UNWIND $rows AS row
                MATCH (a:Card {code: row.codeA})
                MATCH (b:Card {code: row.codeB})
                MERGE (a)-[r:CO_OCCURS_WITH {format: $fmt}]->(b)
                SET r.coDeckCount = row.coDeckCount,
                    r.supportRate = row.supportRate,
                    r.lift = row.lift,
                    r.pmi = row.pmi,
                    r.npmi = row.npmi,
                    r.avgQtyA = row.avgQtyA,
                    r.avgQtyB = row.avgQtyB,
                    r.updatedAt = datetime()
                """,
                rows=batch,
                fmt=fmt,
            ).consume()

    logger.info(
        "Co-occurrence recomputed for format=%s: %d legal decklists -> %d CO_OCCURS_WITH edges",
        fmt,
        len(deck_records),
        len(edges),
    )
    return CooccurrenceStats(
        format_code=fmt,
        eligible_deck_lists=len(deck_records),
        pairs_materialized=len(edges),
    )
