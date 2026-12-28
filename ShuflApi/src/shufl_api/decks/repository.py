"""Neo4j Layer v2 Repository: Formats, Players, Decks, DeckLists, Tournaments & Telemetry."""

from __future__ import annotations

import logging
import uuid
from dataclasses import dataclass
from typing import Any

from neo4j import Driver

from shufl_api.decks.codec import ResolvedEntry, parse_decklist_text
from shufl_api.decks.models import (
    DeckCardEntry,
    DeckImportRequest,
    TelemetryUploadRequest,
    TournamentImportRequest,
)
from shufl_api.decks.validator import DeckValidationResult, validate_deck_entries

logger = logging.getLogger("shufl_api.decks.repository")


def load_card_index_from_neo4j(driver: Driver, database: str) -> dict[str, dict[str, Any]]:
    """Fetch lightweight card lookup map from Neo4j for decklist parsing & legality validation."""
    with driver.session(database=database) as session:
        rows = session.run(
            """
            MATCH (c:Card)
            RETURN c.code AS code, c.name AS name, c.section AS section,
                   c.color AS color, c.cost AS cost, c.level AS level,
                   c.types AS types, c.hasBurst AS hasBurst
            """
        )
        return {r["code"]: dict(r) for r in rows}


def resolve_request_entries(
    *,
    raw_text: str | None,
    cards: list[DeckCardEntry] | None,
    card_index: dict[str, dict[str, Any]],
) -> tuple[list[ResolvedEntry], list[str], str | None]:
    """Resolve either `raw_text` or structured `cards` into normalized `ResolvedEntry` rows."""
    if raw_text:
        parsed = parse_decklist_text(raw_text, card_index)
        return parsed.entries, parsed.unknown_lines, parsed.suggested_name

    totals: dict[tuple[str, str], int] = {}
    unknown: list[str] = []
    for item in cards or []:
        code = item.code.strip().upper()
        meta = card_index.get(code)
        if meta is None:
            unknown.append(code)
            continue
        section = item.section or meta["section"]
        key = (section, code)
        totals[key] = totals.get(key, 0) + item.quantity

    resolved = [
        ResolvedEntry(code=code, quantity=qty, section=section)
        for (section, code), qty in sorted(totals.items())
    ]
    return resolved, unknown, None


@dataclass
class StoredDeckResult:
    deck_id: str
    version_id: str
    signature: str
    name: str
    format_code: str
    validation: DeckValidationResult
    unknown_lines: list[str]
    link_pair_count: int
    matched_archetype: dict[str, Any] | None = None


def upsert_deck_version(
    driver: Driver,
    database: str,
    req: DeckImportRequest,
    *,
    card_index: dict[str, dict[str, Any]] | None = None,
) -> StoredDeckResult:
    """Validate and idempotently persist `:Format`, `:Player`, `:Deck`, `:DeckVersion`, `:DeckList`."""
    idx = card_index if card_index is not None else load_card_index_from_neo4j(driver, database)
    entries, unknown_lines, suggested_name = resolve_request_entries(
        raw_text=req.raw_text,
        cards=req.cards,
        card_index=idx,
    )
    validation = validate_deck_entries(entries, idx)
    assert validation.metrics is not None
    m = validation.metrics

    deck_id = req.deck_id or str(uuid.uuid4())
    version_id = str(uuid.uuid4())
    deck_name = (req.name or suggested_name or "Untitled Deck").strip()
    fmt = req.format_code.strip().upper()
    share_flag = req.share_for_meta or req.visibility == "public" or req.source == "tournament"

    contains_rows = [
        {"code": e.code, "qty": e.quantity, "section": e.section}
        for e in entries
        if e.section in ("main", "resource")
    ]
    main_codes = [e.code for e in entries if e.section == "main"]

    with driver.session(database=database) as session:
        # Count legal CR 3-2-6-4 Link pairs inside this decklist directly from Neo4j v1 graph
        lp_row = session.run(
            """
            MATCH (u:Card)-[:CAN_LINK_WITH]->(p:Card)
            WHERE u.code IN $codes AND p.code IN $codes
            RETURN count(*) AS cnt
            """,
            codes=main_codes,
        ).single()
        link_pair_count = int(lp_row["cnt"]) if lp_row else 0

        # Format + Deduplicated DeckList
        session.run(
            """
            MERGE (f:Format {code: $fmt})
            ON CREATE SET f.name = $fmt, f.isCurrent = true
            MERGE (dl:DeckList {signature: $sig})
            ON CREATE SET dl.createdAt = datetime(), dl.deckCount = 0, dl.topCutCount = 0
            SET dl.canonicalText = $canonicalText,
                dl.formatCode = $fmt,
                dl.mainCount = $mainCount,
                dl.resourceCount = $resourceCount,
                dl.isLegal = $isLegal,
                dl.validationErrors = $valErrors,
                dl.colors = $colors,
                dl.avgCost = $avgCost,
                dl.avgLevel = $avgLevel,
                dl.unitCount = $unitCount,
                dl.pilotCount = $pilotCount,
                dl.commandCount = $commandCount,
                dl.baseCount = $baseCount,
                dl.burstCount = $burstCount,
                dl.linkPairCount = $linkPairCount,
                dl.shareForMeta = coalesce(dl.shareForMeta, false) OR $shareForMeta,
                dl.updatedAt = datetime()
            MERGE (dl)-[:IN_FORMAT]->(f)
            """,
            fmt=fmt,
            sig=m.signature,
            canonicalText=m.canonical_text,
            mainCount=m.main_count,
            resourceCount=m.resource_count,
            isLegal=validation.is_legal,
            valErrors=validation.errors,
            colors=m.colors,
            avgCost=m.avg_cost,
            avgLevel=m.avg_level,
            unitCount=m.unit_count,
            pilotCount=m.pilot_count,
            commandCount=m.command_count,
            baseCount=m.base_count,
            burstCount=m.burst_count,
            linkPairCount=link_pair_count,
            shareForMeta=share_flag,
        ).consume()

        # DeckList -> Color & Card (:CONTAINS)
        if m.colors:
            session.run(
                """
                MATCH (dl:DeckList {signature: $sig})
                UNWIND $colors AS colName
                MATCH (col:Color {name: colName})
                MERGE (dl)-[:HAS_COLOR]->(col)
                """,
                sig=m.signature,
                colors=m.colors,
            ).consume()

        session.run(
            """
            MATCH (dl:DeckList {signature: $sig})
            UNWIND $rows AS row
            MATCH (c:Card {code: row.code})
            MERGE (dl)-[r:CONTAINS {section: row.section}]->(c)
            SET r.qty = row.qty
            """,
            sig=m.signature,
            rows=contains_rows,
        ).consume()

        # Deck + DeckVersion + optional Player + optional PREVIOUS_VERSION
        session.run(
            """
            MERGE (d:Deck {deckId: $deckId})
            ON CREATE SET d.createdAt = datetime()
            SET d.name = $name,
                d.notes = $notes,
                d.visibility = $visibility,
                d.source = $source,
                d.externalURL = $extUrl,
                d.updatedAt = datetime()
            CREATE (dv:DeckVersion {
                versionId: $versionId,
                versionNumber: $versionNumber,
                label: $label,
                changeNote: $changeNote,
                shareForMeta: $shareForMeta,
                createdAt: datetime()
            })
            MERGE (d)-[:HAS_VERSION {versionNumber: $versionNumber}]->(dv)
            WITH dv
            MATCH (dl:DeckList {signature: $sig})
            MERGE (dv)-[:USES_LIST]->(dl)
            SET dl.deckCount = coalesce(dl.deckCount, 0) + 1
            """,
            deckId=deck_id,
            name=deck_name,
            notes=req.notes,
            visibility=req.visibility,
            source=req.source,
            extUrl=req.external_url,
            versionId=version_id,
            versionNumber=req.version_number,
            label=req.label,
            changeNote=req.change_note,
            shareForMeta=share_flag,
            sig=m.signature,
        ).consume()

        if req.player_id:
            session.run(
                """
                MERGE (p:Player {playerId: $pid})
                ON CREATE SET p.createdAt = datetime()
                SET p.handle = coalesce($handle, p.handle),
                    p.shareForMeta = coalesce(p.shareForMeta, false) OR $shareForMeta
                WITH p
                MATCH (d:Deck {deckId: $deckId})
                MERGE (p)-[:OWNS_DECK]->(d)
                """,
                pid=req.player_id,
                handle=req.player_handle,
                shareForMeta=share_flag,
                deckId=deck_id,
            ).consume()

        if req.previous_version_id:
            session.run(
                """
                MATCH (cur:DeckVersion {versionId: $curId})
                MATCH (prev:DeckVersion {versionId: $prevId})
                MERGE (cur)-[:PREVIOUS_VERSION]->(prev)
                """,
                curId=version_id,
                prevId=req.previous_version_id,
            ).consume()

        # Instant archetype lookup: either already classified or nearest via SLOT_PROFILE overlap
        arch_row = session.run(
            """
            MATCH (dl:DeckList {signature: $sig})
            OPTIONAL MATCH (dl)-[cl:CLASSIFIED_AS]->(a:Archetype)
            WITH dl, a, cl
            LIMIT 1
            RETURN a.slug AS slug, a.name AS name, a.playstyle AS playstyle,
                   cl.confidence AS confidence, cl.method AS method
            """,
            sig=m.signature,
        ).single()

        matched_arch: dict[str, Any] | None = None
        if arch_row and arch_row["slug"]:
            matched_arch = dict(arch_row)
        elif main_codes:
            # Real-time nearest archetype matching by weighted SLOT_PROFILE overlap
            near_row = session.run(
                """
                MATCH (a:Archetype)-[sp:SLOT_PROFILE]->(c:Card)
                WHERE a.formatCode = $fmt AND c.code IN $codes
                WITH a, sum(sp.inclusionRate) AS hitWeight, count(c) AS overlapCards
                MATCH (a)-[allSp:SLOT_PROFILE]->(:Card)
                WHERE allSp.slotType IN ['core', 'staple']
                WITH a, hitWeight, overlapCards, sum(allSp.inclusionRate) AS coreWeight
                WHERE coreWeight > 0
                WITH a, overlapCards, round((hitWeight / coreWeight) * 100) / 100.0 AS score
                WHERE score >= 0.45
                RETURN a.slug AS slug, a.name AS name, a.playstyle AS playstyle,
                       score AS confidence, 'slot_profile_match' AS method
                ORDER BY score DESC, overlapCards DESC
                LIMIT 1
                """,
                fmt=fmt,
                codes=main_codes,
            ).single()
            if near_row and near_row["slug"]:
                matched_arch = dict(near_row)

    return StoredDeckResult(
        deck_id=deck_id,
        version_id=version_id,
        signature=m.signature,
        name=deck_name,
        format_code=fmt,
        validation=validation,
        unknown_lines=unknown_lines,
        link_pair_count=link_pair_count,
        matched_archetype=matched_arch,
    )


def import_tournament_batch(
    driver: Driver,
    database: str,
    req: TournamentImportRequest,
) -> dict[str, Any]:
    """Idempotently ingest a public tournament + standings + decklists."""
    card_index = load_card_index_from_neo4j(driver, database)
    tournament_id = req.tournament_id or str(uuid.uuid4())
    fmt = req.format_code.strip().upper()

    with driver.session(database=database) as session:
        session.run(
            """
            MERGE (f:Format {code: $fmt})
            ON CREATE SET f.name = $fmt, f.isCurrent = true
            MERGE (t:Tournament {tournamentId: $tid})
            SET t.name = $name,
                t.tier = $tier,
                t.location = $location,
                t.playerCount = $playerCount,
                t.date = date($date),
                t.sourceURL = $sourceUrl
            MERGE (t)-[:IN_FORMAT]->(f)
            """,
            fmt=fmt,
            tid=tournament_id,
            name=req.name,
            tier=req.tier,
            location=req.location,
            playerCount=req.player_count,
            date=req.date,
            sourceUrl=req.source_url,
        ).consume()

    ingested = 0
    legal_count = 0
    unique_signatures: set[str] = set()

    for entry in req.entries:
        deck_req = DeckImportRequest(
            name=entry.deck_name or entry.declared_archetype or f"{req.name} — {entry.player_handle}",
            format_code=fmt,
            visibility="public",
            source="tournament",
            share_for_meta=True,
            raw_text=entry.raw_text,
            cards=entry.cards,
        )
        stored = upsert_deck_version(driver, database, deck_req, card_index=card_index)
        ingested += 1
        if stored.validation.is_legal:
            legal_count += 1
        unique_signatures.add(stored.signature)

        with driver.session(database=database) as session:
            session.run(
                """
                MATCH (dv:DeckVersion {versionId: $vid})
                MATCH (t:Tournament {tournamentId: $tid})
                MERGE (dv)-[e:ENTERED_TOURNAMENT]->(t)
                SET e.playerHandle = $handle,
                    e.placement = $placement,
                    e.topCut = $topCut,
                    e.wins = $wins,
                    e.losses = $losses,
                    e.draws = $draws,
                    e.declaredArchetype = $declaredArch
                WITH dv
                MATCH (dv)-[:USES_LIST]->(dl:DeckList)
                SET dl.topCutCount = coalesce(dl.topCutCount, 0) + (CASE WHEN $topCut THEN 1 ELSE 0 END)
                """,
                vid=stored.version_id,
                tid=tournament_id,
                handle=entry.player_handle,
                placement=entry.placement,
                topCut=entry.top_cut,
                wins=entry.wins,
                losses=entry.losses,
                draws=entry.draws,
                declaredArch=entry.declared_archetype,
            ).consume()

    return {
        "tournament_id": tournament_id,
        "format_code": fmt,
        "entries_ingested": ingested,
        "legal_decks": legal_count,
        "unique_deck_lists": len(unique_signatures),
    }


def ingest_telemetry_matches(
    driver: Driver,
    database: str,
    req: TelemetryUploadRequest,
) -> dict[str, Any]:
    """Ingest pseudonymous iOS/Web MatchSessions & MatchRecords, preserving `isRulesDispute`."""
    sessions_saved = 0
    matches_saved = 0
    disputed_count = 0

    with driver.session(database=database) as session:
        session.run(
            """
            MERGE (p:Player {playerId: $pid})
            ON CREATE SET p.createdAt = datetime()
            SET p.handle = coalesce($handle, p.handle),
                p.shareForMeta = $shareForMeta
            """,
            pid=req.player_id,
            handle=req.player_handle,
            shareForMeta=req.share_for_meta,
        ).consume()

        for sess in req.sessions:
            session.run(
                """
                MERGE (ms:MatchSession {sessionId: $sid})
                SET ms.name = $name,
                    ms.context = $ctx,
                    ms.location = $loc,
                    ms.date = datetime($date)
                """,
                sid=sess.session_id,
                name=sess.name,
                ctx=sess.context,
                loc=sess.location,
                date=sess.date,
            ).consume()
            sessions_saved += 1

        for m in req.matches:
            if m.is_rules_dispute:
                disputed_count += 1
            session.run(
                """
                MATCH (p:Player {playerId: $pid})
                MERGE (mr:Match {matchId: $mid})
                SET mr.outcome = $outcome,
                    mr.turnOrder = $turnOrder,
                    mr.opponentColors = $oppColors,
                    mr.opponentArchetypeRaw = $oppArch,
                    mr.didMulligan = $didMulligan,
                    mr.context = $ctx,
                    mr.turnCount = $turnCount,
                    mr.decidingFactor = $decidingFactor,
                    mr.isRulesDispute = $isDispute,
                    mr.rulesDisputeReason = $disputeReason,
                    mr.shareForMeta = $shareForMeta,
                    mr.playedAt = datetime($playedAt)
                MERGE (p)-[:LOGGED_MATCH]->(mr)
                """,
                pid=req.player_id,
                mid=m.match_id,
                outcome=m.outcome,
                turnOrder=m.turn_order,
                oppColors=m.opponent_colors,
                oppArch=m.opponent_archetype,
                didMulligan=m.did_mulligan,
                ctx=m.context,
                turnCount=m.turn_count,
                decidingFactor=m.deciding_factor,
                isDispute=m.is_rules_dispute,
                disputeReason=m.rules_dispute_reason,
                shareForMeta=req.share_for_meta,
                playedAt=m.played_at,
            ).consume()

            if m.session_id:
                session.run(
                    """
                    MATCH (mr:Match {matchId: $mid})
                    MATCH (ms:MatchSession {sessionId: $sid})
                    MERGE (mr)-[:IN_SESSION]->(ms)
                    """,
                    mid=m.match_id,
                    sid=m.session_id,
                ).consume()

            if m.deck_version_id:
                session.run(
                    """
                    MATCH (mr:Match {matchId: $mid})
                    MATCH (dv:DeckVersion {versionId: $vid})
                    MERGE (mr)-[:PLAYED_DECK_VERSION]->(dv)
                    """,
                    mid=m.match_id,
                    vid=m.deck_version_id,
                ).consume()
            elif m.deck_signature:
                session.run(
                    """
                    MATCH (mr:Match {matchId: $mid})
                    MATCH (dl:DeckList {signature: $sig})
                    MERGE (mr)-[:PLAYED_DECK_LIST]->(dl)
                    """,
                    mid=m.match_id,
                    sig=m.deck_signature,
                ).consume()

            if m.key_card_code:
                session.run(
                    """
                    MATCH (mr:Match {matchId: $mid})
                    MATCH (c:Card {code: $code})
                    MERGE (mr)-[:KEY_CARD]->(c)
                    """,
                    mid=m.match_id,
                    code=m.key_card_code.strip().upper(),
                ).consume()

            if m.opponent_archetype.strip():
                session.run(
                    """
                    MATCH (mr:Match {matchId: $mid})
                    MATCH (a:Archetype)
                    WHERE toLower(a.name) = toLower($oppArch) OR toLower(a.slug) = toLower($oppArch)
                    WITH mr, a LIMIT 1
                    MERGE (mr)-[:AGAINST_ARCHETYPE]->(a)
                    """,
                    mid=m.match_id,
                    oppArch=m.opponent_archetype.strip(),
                ).consume()

            matches_saved += 1

    return {
        "player_id": req.player_id,
        "sessions_saved": sessions_saved,
        "matches_saved": matches_saved,
        "rules_dispute_excluded_from_meta": disputed_count,
    }
