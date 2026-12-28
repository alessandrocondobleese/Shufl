"""Graph inspection, synergy search & deck-graph analysis endpoints."""

from __future__ import annotations

from typing import Annotated, Any

from fastapi import APIRouter, HTTPException, Query, Request
from pydantic import BaseModel, Field

router = APIRouter(tags=["graph"])


class DeckEntryInput(BaseModel):
    code: str
    quantity: int = Field(ge=1, le=4)


class DeckAnalyzeRequest(BaseModel):
    cards: list[DeckEntryInput] = Field(min_length=1, max_length=60)


@router.get("/cards/{code}/graph")
def get_card_graph(code: str, request: Request) -> dict[str, Any]:
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    norm_code = code.strip().upper()

    with driver.session(database=db) as session:
        row = session.run(
            """
            MATCH (c:Card {code: $code})
            OPTIONAL MATCH (c)-[:FROM_SERIES]->(sr:Series)
            OPTIONAL MATCH (c)-[:HAS_TRAIT]->(tr:Trait)
            OPTIONAL MATCH (c)-[:DEPLOYABLE_IN]->(z:Zone)
            OPTIONAL MATCH (c)-[hk:HAS_KEYWORD]->(kw:Keyword)
            OPTIONAL MATCH (c)-[:HAS_VARIANT]->(v:CardVariant)
            OPTIONAL MATCH (c)-[:HAS_EFFECT]->(e:Effect)
            OPTIONAL MATCH (e)-[:USES_MECHANIC]->(m:Mechanic)
            OPTIONAL MATCH (e)-[:PRODUCES_STATE]->(ps:GameState)
            OPTIONAL MATCH (e)-[:REQUIRES_STATE]->(rs:GameState)
            RETURN c.code AS code, c.name AS name, c.color AS color, c.level AS level,
                   c.cost AS cost, c.ap AS ap, c.hp AS hp, c.types AS types,
                   c.hasBurst AS hasBurst, c.pilotName AS pilotName, c.rawText AS rawText,
                   collect(DISTINCT sr.name) AS series,
                   collect(DISTINCT tr.name) AS traits,
                   collect(DISTINCT z.name) AS zones,
                   collect(DISTINCT {name: kw.name, value: hk.value}) AS keywords,
                   collect(DISTINCT {id: v.id, rarity: v.rarity, imageURL: v.imageURL, label: v.label}) AS variants,
                   collect(DISTINCT m.code) AS mechanics,
                   collect(DISTINCT ps.code) AS producesStates,
                   collect(DISTINCT rs.code) AS requiresStates
            """,
            code=norm_code,
        ).single()

        if not row:
            raise HTTPException(status_code=404, detail=f"Card {norm_code} not found")

        links = [
            dict(r)
            for r in session.run(
                """
                MATCH (u:Card)-[l:CAN_LINK_WITH]->(p:Card)
                WHERE u.code = $code OR p.code = $code
                RETURN u.code AS unitCode, u.name AS unitName, p.code AS pilotCode,
                       p.name AS pilotName, l.matchType AS matchType,
                       l.matchedValue AS matchedValue, l.sameColor AS sameColor
                ORDER BY l.sameColor DESC, u.level ASC
                LIMIT 25
                """,
                code=norm_code,
            )
        ]

        synergies = [
            dict(r)
            for r in session.run(
                """
                MATCH (a:Card)-[s:SYNERGIZES_WITH]->(b:Card)
                WHERE a.code = $code OR b.code = $code
                RETURN a.code AS sourceCode, a.name AS sourceName, a.color AS sourceColor,
                       b.code AS targetCode, b.name AS targetName, b.color AS targetColor,
                       s.kind AS kind, s.via AS via, s.score AS score, s.reason AS reason
                ORDER BY s.score DESC
                LIMIT 25
                """,
                code=norm_code,
            )
        ]

        counters = [
            dict(r)
            for r in session.run(
                """
                MATCH (a:Card)-[r:COUNTERS]->(b:Card)
                WHERE a.code = $code OR b.code = $code
                RETURN a.code AS sourceCode, a.name AS sourceName,
                       b.code AS targetCode, b.name AS targetName,
                       r.kind AS kind, r.via AS via, r.detail AS detail
                LIMIT 25
                """,
                code=norm_code,
            )
        ]

    card_dict = dict(row)
    card_dict["keywords"] = [k for k in card_dict["keywords"] if k.get("name")]
    card_dict["variants"] = [v for v in card_dict["variants"] if v.get("id")]
    return {
        "card": card_dict,
        "links": links,
        "synergies": synergies,
        "counters": counters,
    }


@router.get("/synergies/search")
def search_synergies(
    request: Request,
    card_code: Annotated[str | None, Query()] = None,
    state: Annotated[str | None, Query()] = None,
    color: Annotated[list[str] | None, Query()] = None,
    limit: Annotated[int, Query(ge=1, le=100)] = 20,
) -> dict[str, Any]:
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    colors = color or []

    with driver.session(database=db) as session:
        rows = [
            dict(r)
            for r in session.run(
                """
                MATCH (a:Card)-[s:SYNERGIZES_WITH]->(b:Card)
                WHERE ($code IS NULL OR a.code = $code OR b.code = $code)
                  AND ($state IS NULL OR s.via CONTAINS $state)
                  AND ($colors = [] OR (a.color IN $colors AND b.color IN $colors))
                RETURN a.code AS sourceCode, a.name AS sourceName, a.color AS sourceColor,
                       b.code AS targetCode, b.name AS targetName, b.color AS targetColor,
                       s.kind AS kind, s.via AS via, s.score AS score, s.reason AS reason
                ORDER BY s.score DESC
                LIMIT $limit
                """,
                code=card_code.upper() if card_code else None,
                state=state,
                colors=colors,
                limit=limit,
            )
        ]
    return {"count": len(rows), "synergies": rows}


@router.post("/decks/analyze-graph")
def analyze_deck_graph(body: DeckAnalyzeRequest, request: Request) -> dict[str, Any]:
    """Analyze a decklist against Neo4j: active Links, internal synergies, missing enablers & top additions."""
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    codes = sorted({entry.code.strip().upper() for entry in body.cards})

    with driver.session(database=db) as session:
        colors_row = session.run(
            """
            MATCH (c:Card) WHERE c.code IN $codes AND c.color <> 'Colorless'
            RETURN collect(DISTINCT c.color) AS colors
            """,
            codes=codes,
        ).single()
        deck_colors = list(colors_row["colors"]) if colors_row else []

        active_links = [
            dict(r)
            for r in session.run(
                """
                MATCH (u:Card)-[l:CAN_LINK_WITH]->(p:Card)
                WHERE u.code IN $codes AND p.code IN $codes
                RETURN u.code AS unitCode, u.name AS unitName,
                       p.code AS pilotCode, p.name AS pilotName,
                       l.matchType AS matchType, l.matchedValue AS matchedValue
                """,
                codes=codes,
            )
        ]

        internal_synergies = [
            dict(r)
            for r in session.run(
                """
                MATCH (a:Card)-[s:SYNERGIZES_WITH]->(b:Card)
                WHERE a.code IN $codes AND b.code IN $codes
                RETURN a.code AS sourceCode, a.name AS sourceName,
                       b.code AS targetCode, b.name AS targetName,
                       s.kind AS kind, s.via AS via, s.score AS score, s.reason AS reason
                ORDER BY s.score DESC
                LIMIT 30
                """,
                codes=codes,
            )
        ]

        suggested_additions = [
            dict(r)
            for r in session.run(
                """
                MATCH (cand:Card)-[s:SYNERGIZES_WITH]->(inDeck:Card)
                WHERE NOT cand.code IN $codes
                  AND inDeck.code IN $codes
                  AND cand.section = 'main'
                  AND ($colors = [] OR cand.color IN $colors OR cand.color = 'Colorless')
                RETURN cand.code AS code, cand.name AS name, cand.color AS color,
                       cand.level AS level, cand.cost AS cost,
                       count(DISTINCT inDeck) AS deckConnections,
                       round(sum(s.score), 2) AS totalScore,
                       collect(DISTINCT s.via)[0..4] AS viaReasons
                ORDER BY totalScore DESC, deckConnections DESC
                LIMIT 15
                """,
                codes=codes,
                colors=deck_colors[:2],
            )
        ]

    return {
        "deck_colors": deck_colors,
        "legal_color_count": len(deck_colors) <= 2,
        "active_links": active_links,
        "internal_synergies": internal_synergies,
        "suggested_additions": suggested_additions,
    }
