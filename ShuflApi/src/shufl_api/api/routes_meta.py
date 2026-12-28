"""FastAPI Layer v2 routes: Meta Archetypes, Core/Flex Slot Profiles, Co-occurrence & Admin Recompute."""

from __future__ import annotations

from typing import Annotated, Any

from fastapi import APIRouter, Header, HTTPException, Query, Request
from pydantic import BaseModel, Field

from shufl_api.meta.service import recompute_meta_for_format

router = APIRouter(tags=["meta-v2"])


class MetaRecomputeRequest(BaseModel):
    format_code: str = "STANDARD"
    min_support_decks: int = Field(default=2, ge=1, le=50)
    min_npmi: float = Field(default=0.05, ge=-1.0, le=1.0)
    similarity_cutoff: float = Field(default=0.25, ge=0.05, le=0.95)


@router.get("/v2/meta/archetypes")
def list_meta_archetypes(
    request: Request,
    format_code: Annotated[str, Query()] = "STANDARD",
    limit: Annotated[int, Query(ge=1, le=50)] = 20,
) -> dict[str, Any]:
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    fmt = format_code.strip().upper()

    with driver.session(database=db) as session:
        rows = [
            dict(r)
            for r in session.run(
                """
                MATCH (a:Archetype {formatCode: $fmt})
                OPTIONAL MATCH (a)-[sp:SLOT_PROFILE]->(c:Card)
                WITH a,
                     count(CASE WHEN sp.slotType = 'core' THEN 1 END) AS coreCount,
                     count(CASE WHEN sp.slotType = 'staple' THEN 1 END) AS stapleCount,
                     count(CASE WHEN sp.slotType = 'flex' THEN 1 END) AS flexCount,
                     count(CASE WHEN sp.slotType = 'tech' THEN 1 END) AS techCount
                OPTIONAL MATCH (m:Match)-[:PLAYED_DECK_VERSION]->(:DeckVersion)-[:USES_LIST]->(:DeckList)-[:CLASSIFIED_AS]->(a)
                WHERE m.isRulesDispute = false AND m.shareForMeta = true
                WITH a, coreCount, stapleCount, flexCount, techCount,
                     count(m) AS matchCount,
                     count(CASE WHEN m.outcome = 'win' THEN 1 END) AS wins,
                     count(CASE WHEN m.turnOrder = 'first' AND m.outcome = 'win' THEN 1 END) AS winsFirst,
                     count(CASE WHEN m.turnOrder = 'first' THEN 1 END) AS gamesFirst,
                     count(CASE WHEN m.turnOrder = 'second' AND m.outcome = 'win' THEN 1 END) AS winsSecond,
                     count(CASE WHEN m.turnOrder = 'second' THEN 1 END) AS gamesSecond
                RETURN a.slug AS slug, a.name AS name, a.colors AS colors,
                       a.playstyle AS playstyle, a.coreTraits AS coreTraits,
                       a.bossCardCodes AS bossCardCodes,
                       coalesce(a.deckListCount, 0) AS deckListCount,
                       coalesce(a.metaShare, 0.0) AS metaShare,
                       {core: coreCount, staple: stapleCount, flex: flexCount, tech: techCount} AS slotCounts,
                       {
                           matches: matchCount,
                           winRate: CASE WHEN matchCount > 0 THEN round(toFloat(wins) / matchCount, 4) ELSE null END,
                           goingFirstWinRate: CASE WHEN gamesFirst > 0 THEN round(toFloat(winsFirst) / gamesFirst, 4) ELSE null END,
                           goingSecondWinRate: CASE WHEN gamesSecond > 0 THEN round(toFloat(winsSecond) / gamesSecond, 4) ELSE null END
                       } AS telemetry
                ORDER BY metaShare DESC, deckListCount DESC
                LIMIT $limit
                """,
                fmt=fmt,
                limit=limit,
            )
        ]
    return {"format_code": fmt, "count": len(rows), "archetypes": rows}


@router.get("/v2/meta/archetypes/{slug}")
def get_archetype_detail(slug: str, request: Request) -> dict[str, Any]:
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database

    with driver.session(database=db) as session:
        arch = session.run(
            """
            MATCH (a:Archetype {slug: $slug})
            RETURN a.slug AS slug, a.name AS name, a.formatCode AS formatCode,
                   a.colors AS colors, a.playstyle AS playstyle,
                   a.coreTraits AS coreTraits, a.bossCardCodes AS bossCardCodes,
                   a.deckListCount AS deckListCount, a.metaShare AS metaShare
            """,
            slug=slug,
        ).single()
        if not arch:
            raise HTTPException(status_code=404, detail=f"Archetype {slug} not found")

        slots = [
            dict(r)
            for r in session.run(
                """
                MATCH (a:Archetype {slug: $slug})-[sp:SLOT_PROFILE]->(c:Card)
                RETURN c.code AS code, c.name AS name, c.color AS color,
                       c.level AS level, c.cost AS cost, c.types AS types,
                       sp.slotType AS slotType, sp.inclusionRate AS inclusionRate,
                       sp.avgCopies AS avgCopies
                ORDER BY sp.inclusionRate DESC, sp.avgCopies DESC, c.code ASC
                """,
                slug=slug,
            )
        ]

        matchups = [
            dict(r)
            for r in session.run(
                """
                MATCH (m:Match)-[:PLAYED_DECK_VERSION]->(:DeckVersion)-[:USES_LIST]->(:DeckList)-[:CLASSIFIED_AS]->(a:Archetype {slug: $slug})
                WHERE m.isRulesDispute = false AND m.shareForMeta = true
                OPTIONAL MATCH (m)-[:AGAINST_ARCHETYPE]->(opp:Archetype)
                WITH coalesce(opp.name, CASE WHEN m.opponentArchetypeRaw <> '' THEN m.opponentArchetypeRaw ELSE 'Unknown' END) AS opponent,
                     count(m) AS games,
                     count(CASE WHEN m.outcome = 'win' THEN 1 END) AS wins,
                     count(CASE WHEN m.outcome = 'loss' THEN 1 END) AS losses,
                     count(CASE WHEN m.outcome = 'draw' THEN 1 END) AS draws
                RETURN opponent, games, wins, losses, draws,
                       round(toFloat(wins) / games, 4) AS winRate
                ORDER BY games DESC
                """,
                slug=slug,
            )
        ]

    grouped: dict[str, list[dict[str, Any]]] = {"core": [], "staple": [], "flex": [], "tech": []}
    for row in slots:
        bucket = row["slotType"]
        if bucket in grouped:
            grouped[bucket].append(row)

    return {
        "archetype": dict(arch),
        "slots": grouped,
        "matchups": matchups,
    }


@router.get("/v2/cards/{code}/cooccurrence")
def get_card_cooccurrence(
    code: str,
    request: Request,
    format_code: Annotated[str, Query()] = "STANDARD",
    color: Annotated[list[str] | None, Query()] = None,
    limit: Annotated[int, Query(ge=1, le=50)] = 20,
) -> dict[str, Any]:
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    norm_code = code.strip().upper()
    fmt = format_code.strip().upper()
    colors = color or []

    with driver.session(database=db) as session:
        rows = [
            dict(r)
            for r in session.run(
                """
                MATCH (a:Card {code: $code})-[r:CO_OCCURS_WITH {format: $fmt}]-(b:Card)
                WHERE $colors = [] OR b.color IN $colors OR b.color = 'Colorless'
                RETURN b.code AS code, b.name AS name, b.color AS color,
                       b.level AS level, b.cost AS cost, b.types AS types,
                       r.coDeckCount AS coDeckCount, r.supportRate AS supportRate,
                       r.npmi AS npmi, r.pmi AS pmi, r.lift AS lift
                ORDER BY r.npmi DESC, r.supportRate DESC
                LIMIT $limit
                """,
                code=norm_code,
                fmt=fmt,
                colors=colors,
                limit=limit,
            )
        ]
    return {"card_code": norm_code, "format_code": fmt, "count": len(rows), "pairs": rows}


@router.post("/admin/meta/recompute")
def admin_recompute_meta(
    body: MetaRecomputeRequest,
    request: Request,
    x_admin_key: Annotated[str | None, Header()] = None,
) -> dict[str, Any]:
    expected = request.app.state.settings.admin_api_key
    if not expected or x_admin_key != expected:
        raise HTTPException(status_code=401, detail="Invalid or missing X-Admin-Key")
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    return recompute_meta_for_format(
        driver,
        db,
        format_code=body.format_code,
        min_support_decks=body.min_support_decks,
        min_npmi=body.min_npmi,
        similarity_cutoff=body.similarity_cutoff,
    )
