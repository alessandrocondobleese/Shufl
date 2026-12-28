"""Hybrid v1 + v2 Deck Recommender combining structural synergies, PMI co-occurrence & archetype slots."""

from __future__ import annotations

from typing import Any

from neo4j import Driver


def recommend_for_deck(
    driver: Driver,
    database: str,
    *,
    card_quantities: dict[str, int],
    format_code: str = "STANDARD",
    limit: int = 15,
) -> dict[str, Any]:
    """
    Recommend legal card additions for a deck by blending:
    - Layer v1: `SYNERGIZES_WITH` + `CAN_LINK_WITH` structural/semantic graph connections
    - Layer v2: `CO_OCCURS_WITH` statistical NPMI/support across competitive decks
    - Layer v2: Missing `core`/`staple`/`flex` cards from the deck's closest `:Archetype`
    """
    fmt = format_code.strip().upper()
    in_deck_codes = sorted(card_quantities.keys())
    at_max_copies = sorted(code for code, qty in card_quantities.items() if qty >= 4)

    with driver.session(database=database) as session:
        col_row = session.run(
            """
            MATCH (c:Card)
            WHERE c.code IN $codes AND c.color <> 'Colorless'
            RETURN collect(DISTINCT c.color) AS colors
            """,
            codes=in_deck_codes,
        ).single()
        deck_colors = sorted(col_row["colors"]) if col_row else []
        # If deck already has 2 colors, restrict candidates to those 2 colors + Colorless
        restricted_colors = deck_colors[:2] if len(deck_colors) >= 2 else []

        # 1. Detect closest Archetype via SLOT_PROFILE overlap
        arch_row = session.run(
            """
            MATCH (a:Archetype {formatCode: $fmt})-[sp:SLOT_PROFILE]->(c:Card)
            WHERE c.code IN $codes
            WITH a, sum(sp.inclusionRate) AS hitWeight, count(c) AS overlapCards
            MATCH (a)-[coreSp:SLOT_PROFILE]->(:Card)
            WHERE coreSp.slotType IN ['core', 'staple']
            WITH a, hitWeight, overlapCards, sum(coreSp.inclusionRate) AS coreWeight
            WHERE coreWeight > 0
            WITH a, overlapCards, round((hitWeight / coreWeight) * 100) / 100.0 AS score
            RETURN a.slug AS slug, a.name AS name, a.playstyle AS playstyle,
                   a.colors AS colors, a.metaShare AS metaShare, score
            ORDER BY score DESC, overlapCards DESC
            LIMIT 1
            """,
            fmt=fmt,
            codes=in_deck_codes,
        ).single()
        matched_archetype = dict(arch_row) if arch_row else None

        # 2. Layer v1 structural/semantic synergies
        v1_rows = [
            dict(r)
            for r in session.run(
                """
                MATCH (cand:Card)-[s:SYNERGIZES_WITH]-(inDeck:Card)
                WHERE inDeck.code IN $inDeck
                  AND NOT cand.code IN $atMax
                  AND cand.section = 'main'
                  AND ($colors = [] OR cand.color IN $colors OR cand.color = 'Colorless')
                RETURN cand.code AS code, cand.name AS name, cand.color AS color,
                       cand.level AS level, cand.cost AS cost, cand.types AS types,
                       count(DISTINCT inDeck) AS connections,
                       sum(s.score) AS rawV1Score,
                       collect(DISTINCT s.via)[0..4] AS v1Reasons
                ORDER BY rawV1Score DESC
                LIMIT 40
                """,
                inDeck=in_deck_codes,
                atMax=at_max_copies,
                colors=restricted_colors,
            )
        ]

        # 3. Layer v2 statistical CO_OCCURS_WITH (NPMI * support)
        v2_cooc_rows = [
            dict(r)
            for r in session.run(
                """
                MATCH (cand:Card)-[co:CO_OCCURS_WITH {format: $fmt}]-(inDeck:Card)
                WHERE inDeck.code IN $inDeck
                  AND NOT cand.code IN $atMax
                  AND cand.section = 'main'
                  AND ($colors = [] OR cand.color IN $colors OR cand.color = 'Colorless')
                RETURN cand.code AS code, cand.name AS name, cand.color AS color,
                       cand.level AS level, cand.cost AS cost, cand.types AS types,
                       count(DISTINCT inDeck) AS coConnections,
                       avg(co.npmi) AS avgNpmi,
                       max(co.supportRate) AS maxSupport,
                       sum(co.npmi * (0.5 + co.supportRate)) AS rawCoocScore
                ORDER BY rawCoocScore DESC
                LIMIT 40
                """,
                fmt=fmt,
                inDeck=in_deck_codes,
                atMax=at_max_copies,
                colors=restricted_colors,
            )
        ]

        # 4. Layer v2 Archetype Core/Staple/Flex missing slots
        v2_slot_rows: list[dict[str, Any]] = []
        if matched_archetype:
            v2_slot_rows = [
                dict(r)
                for r in session.run(
                    """
                    MATCH (a:Archetype {slug: $slug})-[sp:SLOT_PROFILE]->(cand:Card)
                    WHERE NOT cand.code IN $atMax
                      AND cand.section = 'main'
                      AND ($colors = [] OR cand.color IN $colors OR cand.color = 'Colorless')
                    RETURN cand.code AS code, cand.name AS name, cand.color AS color,
                           cand.level AS level, cand.cost AS cost, cand.types AS types,
                           sp.slotType AS slotType, sp.inclusionRate AS inclusionRate,
                           sp.avgCopies AS avgCopies
                    ORDER BY sp.inclusionRate DESC
                    LIMIT 30
                    """,
                    slug=matched_archetype["slug"],
                    atMax=at_max_copies,
                    colors=restricted_colors,
                )
            ]

    # Blend normalized scores transparently across v1 + v2 signals
    candidates: dict[str, dict[str, Any]] = {}

    def ensure_cand(row: dict[str, Any]) -> dict[str, Any]:
        code = row["code"]
        if code not in candidates:
            candidates[code] = {
                "code": code,
                "name": row["name"],
                "color": row["color"],
                "level": row["level"],
                "cost": row["cost"],
                "types": row["types"],
                "current_copies": card_quantities.get(code, 0),
                "v1_synergy_score": 0.0,
                "v2_cooccurrence_score": 0.0,
                "v2_archetype_score": 0.0,
                "archetype_slot": None,
                "suggested_copies": None,
                "reasons": [],
            }
        return candidates[code]

    max_v1 = max((float(r["rawV1Score"]) for r in v1_rows), default=1.0) or 1.0
    for r in v1_rows:
        c = ensure_cand(r)
        c["v1_synergy_score"] = round(float(r["rawV1Score"]) / max_v1, 3)
        c["reasons"].append(
            f"v1 graph synergy with {r['connections']} deck cards ({', '.join(r['v1Reasons'][:3])})"
        )

    max_cooc = max((float(r["rawCoocScore"]) for r in v2_cooc_rows), default=1.0) or 1.0
    for r in v2_cooc_rows:
        c = ensure_cand(r)
        c["v2_cooccurrence_score"] = round(float(r["rawCoocScore"]) / max_cooc, 3)
        c["reasons"].append(
            f"v2 meta co-occurrence with {r['coConnections']} deck cards "
            f"(avg NPMI {round(float(r['avgNpmi']), 2)})"
        )

    slot_weights = {"core": 1.0, "staple": 0.75, "flex": 0.45, "tech": 0.25}
    for r in v2_slot_rows:
        c = ensure_cand(r)
        slot_type = r["slotType"]
        inc = float(r["inclusionRate"])
        c["v2_archetype_score"] = round(slot_weights.get(slot_type, 0.2) * inc, 3)
        c["archetype_slot"] = slot_type
        c["suggested_copies"] = max(1, min(4, round(float(r["avgCopies"]))))
        c["reasons"].append(
            f"v2 archetype {slot_type} slot ({round(inc * 100)}% of lists, avg {r['avgCopies']}x)"
        )

    ranked = []
    for cand in candidates.values():
        total = (
            0.35 * cand["v1_synergy_score"]
            + 0.35 * cand["v2_cooccurrence_score"]
            + 0.30 * cand["v2_archetype_score"]
        )
        cand["total_score"] = round(total, 4)
        ranked.append(cand)

    ranked.sort(key=lambda x: (-x["total_score"], x["level"], x["code"]))
    return {
        "format_code": fmt,
        "deck_colors": deck_colors,
        "matched_archetype": matched_archetype,
        "recommendations": ranked[:limit],
    }
