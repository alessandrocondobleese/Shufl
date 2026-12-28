"""Stage 2: Deterministic, idempotent Neo4j ingestion of the Gundam TCG Knowledge Graph."""

from __future__ import annotations

import logging
import uuid
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any

from neo4j import Driver, GraphDatabase

from shufl_api.catalog.models import EnrichedCard, EnrichedCatalogDocument
from shufl_api.catalog.normalizer import match_link_cr_3_2_6_4, normalize_key
from shufl_api.config import Settings
from shufl_api.pipeline.effect_preprocess import (
    match_conditional_pair_trigger,
    preprocess_card_effects,
)

logger = logging.getLogger("shufl_api.pipeline.ingest")

CARD_TYPE_TO_LABEL: dict[str, str] = {
    "UNIT": "Unit",
    "PILOT": "Pilot",
    "COMMAND": "Command",
    "BASE": "Base",
    "RESOURCE": "Resource",
    "UNIT TOKEN": "UnitToken",
    "BASE TOKEN": "BaseToken",
    "EX BASE": "ExBase",
    "EX RESOURCE": "ExResource",
}


def infer_set_type(set_code: str) -> str:
    upper = set_code.upper()
    if upper.startswith("ST"):
        return "starter"
    if upper.startswith("GD"):
        return "booster"
    if upper.startswith("EB"):
        return "extra_booster"
    if upper in ("T", "EXB", "EXBP", "EXR", "EXRP", "R", "RP"):
        return "resource_or_token"
    return "promo_or_other"


def infer_product_kind(product_name: str) -> str:
    low = product_name.casefold()
    if "starter" in low or "[st" in low:
        return "starter"
    if "promo" in low or "event" in low or "tournament" in low or "championship" in low:
        return "promo"
    if "booster" in low or "[gd" in low or "[eb" in low:
        return "booster"
    return "other"


def is_proactive_early_play(card: EnrichedCard) -> bool:
    """Mirror of Shufl iOS `Card.isProactiveEarlyPlay` for consistent analytics across stack."""
    if "UNIT" in card.types or "BASE" in card.types:
        return True
    if "COMMAND" not in card.types:
        return False
    has_main = any("main" in t.casefold() for t in card.triggers)
    has_action = any("action" in t.casefold() for t in card.triggers)
    if not (has_main or (not has_action and bool(card.triggers)) or not card.triggers):
        return False
    combined = " ".join(e.description for e in card.effects).casefold()
    proactive_markers = (
        "draw ",
        "look at the top",
        "deploy ",
        "place 1 ex resource",
        "place up to 1 ex resource",
        "resource area",
    )
    if not any(m in combined for m in proactive_markers):
        return False
    target_markers = (
        "choose 1 of your ",
        "choose 1 enemy ",
        "choose up to 1 enemy ",
        "choose 1 active ",
        "choose 1 rested ",
        "choose 1 link unit",
    )
    return not any(m in combined for m in target_markers)


def build_card_raw_text(card: EnrichedCard) -> str:
    """Canonical searchable English text used for Full-Text index & Card embeddings."""
    parts = [
        f"[{card.code}] {card.name}",
        f"Types: {' / '.join(card.types)}",
        f"Color: {card.color or 'Colorless'} | Lv.{card.level} | Cost {card.cost}",
    ]
    if "UNIT" in card.types or "UNIT TOKEN" in card.types:
        parts.append(f"Stats: AP {card.ap} / HP {card.hp}")
    elif "PILOT" in card.types:
        parts.append(f"Pilot Bonus: +{card.ap}/+{card.hp}")
    elif "BASE" in card.types or "EX BASE" in card.types:
        parts.append(f"Base HP: {card.hp}")
    if card.pilot_name:
        parts.append(f"Pilot Identity: {card.pilot_name}")
    if card.traits:
        parts.append(f"Traits: {', '.join(card.traits)}")
    if card.series:
        parts.append(f"Series: {', '.join(card.series)}")
    if card.keywords:
        kw_str = ", ".join(
            f"{k.name} {k.value}" if k.value is not None else k.name for k in card.keywords
        )
        parts.append(f"Keywords: {kw_str}")
    if not card.link.is_empty:
        link_parts = card.link.pilots + [f"({t})" for t in card.link.traits]
        parts.append(f"Link: {' / '.join(link_parts)}")
    for eff in card.effects:
        trig_str = "".join(f"[{t}]" for t in eff.triggers)
        parts.append(f"{trig_str} {eff.description}".strip())
    return "\n".join(parts)


@dataclass
class DeterministicGraphPayload:
    sets: list[dict[str, Any]] = field(default_factory=list)
    series: list[dict[str, Any]] = field(default_factory=list)
    products: list[dict[str, Any]] = field(default_factory=list)
    colors: list[dict[str, Any]] = field(default_factory=list)
    traits: list[dict[str, Any]] = field(default_factory=list)
    zones: list[dict[str, Any]] = field(default_factory=list)
    keywords: list[dict[str, Any]] = field(default_factory=list)
    triggers: list[dict[str, Any]] = field(default_factory=list)
    pilot_identities: list[dict[str, Any]] = field(default_factory=list)
    cards: list[dict[str, Any]] = field(default_factory=list)
    cards_by_label: dict[str, list[str]] = field(default_factory=dict)
    variants: list[dict[str, Any]] = field(default_factory=list)
    variant_products: list[dict[str, Any]] = field(default_factory=list)
    card_series: list[dict[str, Any]] = field(default_factory=list)
    card_traits: list[dict[str, Any]] = field(default_factory=list)
    card_referenced_traits: list[dict[str, Any]] = field(default_factory=list)
    card_zones: list[dict[str, Any]] = field(default_factory=list)
    card_keywords: list[dict[str, Any]] = field(default_factory=list)
    card_tokens: list[dict[str, Any]] = field(default_factory=list)
    pilot_represents: list[dict[str, Any]] = field(default_factory=list)
    link_req_pilots: list[dict[str, Any]] = field(default_factory=list)
    link_req_traits: list[dict[str, Any]] = field(default_factory=list)
    can_link_edges: list[dict[str, Any]] = field(default_factory=list)
    can_trigger_pair_edges: list[dict[str, Any]] = field(default_factory=list)
    effects: list[dict[str, Any]] = field(default_factory=list)
    effect_triggers: list[dict[str, Any]] = field(default_factory=list)


def build_deterministic_graph_payload(doc: EnrichedCatalogDocument) -> DeterministicGraphPayload:
    """Pure, deterministic transformation of `EnrichedCatalogDocument` into Neo4j node/edge batches."""
    payload = DeterministicGraphPayload()

    set_codes: set[str] = set()
    series_names: set[str] = set()
    product_names: set[str] = set()
    color_names: set[str] = set()
    trait_names: set[str] = set()
    zone_names: set[str] = set()
    keyword_names: set[str] = set()
    trigger_names: set[str] = set()
    pilot_id_map: dict[str, str] = {}

    pilots: list[EnrichedCard] = [c for c in doc.cards if "PILOT" in c.types]
    units: list[EnrichedCard] = [c for c in doc.cards if "UNIT" in c.types]
    all_codes = {c.code for c in doc.cards}

    for card in doc.cards:
        set_codes.add(card.set_code)
        color_name = card.color or "Colorless"
        color_names.add(color_name)

        is_dual = "PILOT" in card.types and "COMMAND" in card.types
        is_action = "COMMAND" in card.types and any("action" in t.casefold() for t in card.triggers)
        stat_total = card.ap + card.hp
        stat_efficiency = round(stat_total / max(card.cost, 1), 4) if ("UNIT" in card.types) else 0.0

        payload.cards.append(
            {
                "code": card.code,
                "setCode": card.set_code,
                "name": card.name,
                "section": card.section,
                "cost": card.cost,
                "level": card.level,
                "color": color_name,
                "types": card.types,
                "ap": card.ap,
                "hp": card.hp,
                "statTotal": stat_total,
                "statEfficiency": stat_efficiency,
                "hasBurst": card.has_burst,
                "isDualPilotCommand": is_dual,
                "isProactiveEarlyPlay": is_proactive_early_play(card),
                "isActionPlayable": is_action,
                "pilotName": card.pilot_name,
                "rawText": build_card_raw_text(card),
                "contentHash": card.content_hash,
            }
        )

        for t in card.types:
            label = CARD_TYPE_TO_LABEL.get(t)
            if label:
                payload.cards_by_label.setdefault(label, []).append(card.code)

        for s in card.series:
            series_names.add(s)
            payload.card_series.append({"code": card.code, "series": s})

        for tr in card.traits:
            trait_names.add(tr)
            payload.card_traits.append({"code": card.code, "trait": tr})

        for ref_tr in card.referenced_traits:
            trait_names.add(ref_tr)
            payload.card_referenced_traits.append({"code": card.code, "trait": ref_tr})

        for z in card.zones:
            zone_names.add(z)
            payload.card_zones.append({"code": card.code, "zone": z})

        for kw in card.keywords:
            keyword_names.add(kw.name)
            payload.card_keywords.append(
                {"code": card.code, "keyword": kw.name, "value": kw.value}
            )

        for tok_code in card.token_codes:
            if tok_code in all_codes:
                payload.card_tokens.append({"code": card.code, "tokenCode": tok_code})

        if card.pilot_name:
            norm_pilot = normalize_key(card.pilot_name)
            pilot_id_map.setdefault(norm_pilot, card.pilot_name)
            payload.pilot_represents.append({"code": card.code, "normalizedName": norm_pilot})

        for req_p in card.link.pilots:
            norm_req = normalize_key(req_p)
            pilot_id_map.setdefault(norm_req, req_p)
            payload.link_req_pilots.append({"code": card.code, "normalizedName": norm_req})

        for req_tr in card.link.traits:
            trait_names.add(req_tr)
            payload.link_req_traits.append({"code": card.code, "trait": req_tr})

        for idx, var in enumerate(card.variants):
            payload.variants.append(
                {
                    "id": var.id,
                    "cardCode": card.code,
                    "isDefault": idx == 0,
                    "rarity": var.rarity,
                    "isAltArt": var.is_alt_art,
                    "imageName": var.image_name,
                    "imageURL": var.image_url,
                    "label": var.label,
                    "sourceURL": var.source_url,
                }
            )
            for p_idx, prod in enumerate(var.products):
                product_names.add(prod)
                payload.variant_products.append(
                    {"variantId": var.id, "product": prod, "isPrimary": p_idx == 0}
                )

        # Preprocessed Effects + Normalized Triggers
        preprocessed = preprocess_card_effects(card)
        for eff in preprocessed:
            payload.effects.append(
                {
                    "id": eff.id,
                    "cardCode": eff.card_code,
                    "index": eff.index,
                    "rawDescription": eff.raw_description,
                    "activationCost": eff.activation_cost,
                    "oncePerTurn": eff.once_per_turn,
                    "isBurstEffect": eff.is_burst_effect,
                    "isMultiplayerScaling": eff.is_multiplayer_scaling,
                    "effectHash": eff.effect_hash,
                }
            )
            for trig in eff.triggers:
                trigger_names.add(trig.base_name)
                payload.effect_triggers.append(
                    {
                        "effectId": eff.id,
                        "trigger": trig.base_name,
                        **trig.to_rel_props(),
                    }
                )
                # Precompute conditional Pair trigger edges (`CAN_TRIGGER_PAIR_EFFECT`)
                if "UNIT" in card.types and trig.is_conditional_pair_trigger:
                    for pilot in pilots:
                        reason = match_conditional_pair_trigger(trig, pilot)
                        if reason is not None:
                            payload.can_trigger_pair_edges.append(
                                {
                                    "unitCode": card.code,
                                    "pilotCode": pilot.code,
                                    "reason": reason,
                                    "sameColor": (card.color == pilot.color)
                                    and (card.color is not None),
                                }
                            )

    # Precompute CR 3-2-6-4 Link edges (`CAN_LINK_WITH`) across all Units x Pilots (incl. 77 duals)
    for unit in units:
        if unit.link.is_empty:
            continue
        for pilot in pilots:
            matched = match_link_cr_3_2_6_4(
                unit_link_pilots=unit.link.pilots,
                unit_link_traits=unit.link.traits,
                pilot_name=pilot.pilot_name,
                pilot_traits=pilot.traits,
            )
            if matched is None:
                continue
            match_type, matched_value = matched
            payload.can_link_edges.append(
                {
                    "unitCode": unit.code,
                    "pilotCode": pilot.code,
                    "matchType": match_type,
                    "matchedValue": matched_value,
                    "sameColor": (unit.color == pilot.color) and (unit.color is not None),
                    "combinedCost": unit.cost + pilot.cost,
                    "minPlayableLevel": max(unit.level, pilot.level),
                }
            )

    payload.sets = [
        {"code": sc, "setType": infer_set_type(sc)} for sc in sorted(set_codes)
    ]
    payload.series = [{"name": s} for s in sorted(series_names)]
    payload.products = [
        {"name": p, "productKind": infer_product_kind(p)} for p in sorted(product_names)
    ]
    payload.colors = [{"name": c} for c in sorted(color_names)]
    payload.traits = [{"name": t} for t in sorted(trait_names)]
    payload.zones = [{"name": z} for z in sorted(zone_names)]
    payload.keywords = [{"name": k} for k in sorted(keyword_names)]
    payload.triggers = [{"name": t} for t in sorted(trigger_names)]
    payload.pilot_identities = [
        {"normalizedName": norm, "displayName": disp}
        for norm, disp in sorted(pilot_id_map.items())
    ]

    return payload


@dataclass
class IngestStats:
    run_id: str
    cards: int
    variants: int
    sets: int
    series: int
    products: int
    effects: int
    can_link_edges: int
    can_trigger_pair_edges: int


def _batched(rows: list[dict[str, Any]], batch_size: int = 500) -> list[list[dict[str, Any]]]:
    return [rows[i : i + batch_size] for i in range(0, len(rows), batch_size)]


def ingest_deterministic_to_neo4j(
    driver: Driver,
    settings: Settings,
    doc: EnrichedCatalogDocument,
    *,
    mode: str = "deterministic",
) -> IngestStats:
    """Execute idempotent batched MERGE ingestion into Neo4j and record a `:SyncRun` node."""
    payload = build_deterministic_graph_payload(doc)
    run_id = str(uuid.uuid4())
    started_at = datetime.now(UTC).isoformat()

    with driver.session(database=settings.neo4j_database) as session:
        session.run(
            """
            CREATE (r:SyncRun {
                runId: $runId,
                mode: $mode,
                status: 'running',
                startedAt: datetime($startedAt)
            })
            """,
            runId=run_id,
            mode=mode,
            startedAt=started_at,
        ).consume()

        try:
            # 1. Dimension / lookup nodes
            session.run(
                "UNWIND $rows AS row MERGE (s:Set {code: row.code}) SET s.setType = row.setType",
                rows=payload.sets,
            ).consume()
            session.run(
                "UNWIND $rows AS row MERGE (:Series {name: row.name})",
                rows=payload.series,
            ).consume()
            session.run(
                "UNWIND $rows AS row MERGE (p:Product {name: row.name}) "
                "SET p.productKind = row.productKind",
                rows=payload.products,
            ).consume()
            session.run(
                "UNWIND $rows AS row MERGE (:Color {name: row.name})",
                rows=payload.colors,
            ).consume()
            session.run(
                "UNWIND $rows AS row MERGE (:Trait {name: row.name})",
                rows=payload.traits,
            ).consume()
            session.run(
                "UNWIND $rows AS row MERGE (:Zone {name: row.name})",
                rows=payload.zones,
            ).consume()
            session.run(
                "UNWIND $rows AS row MERGE (:Keyword {name: row.name})",
                rows=payload.keywords,
            ).consume()
            session.run(
                "UNWIND $rows AS row MERGE (:Trigger {name: row.name})",
                rows=payload.triggers,
            ).consume()
            session.run(
                "UNWIND $rows AS row MERGE (pi:PilotIdentity {normalizedName: row.normalizedName}) "
                "SET pi.displayName = row.displayName",
                rows=payload.pilot_identities,
            ).consume()

            # 2. Core :Card nodes + :IN_SET + :HAS_COLOR
            for batch in _batched(payload.cards):
                session.run(
                    """
                    UNWIND $rows AS row
                    MERGE (c:Card {code: row.code})
                    SET c.setCode = row.setCode,
                        c.name = row.name,
                        c.section = row.section,
                        c.cost = row.cost,
                        c.level = row.level,
                        c.color = row.color,
                        c.types = row.types,
                        c.ap = row.ap,
                        c.hp = row.hp,
                        c.statTotal = row.statTotal,
                        c.statEfficiency = row.statEfficiency,
                        c.hasBurst = row.hasBurst,
                        c.isDualPilotCommand = row.isDualPilotCommand,
                        c.isProactiveEarlyPlay = row.isProactiveEarlyPlay,
                        c.isActionPlayable = row.isActionPlayable,
                        c.pilotName = row.pilotName,
                        c.rawText = row.rawText,
                        c.contentHash = row.contentHash,
                        c.updatedAt = datetime()
                    WITH c, row
                    MATCH (s:Set {code: row.setCode})
                    MERGE (c)-[:IN_SET]->(s)
                    WITH c, row
                    MATCH (col:Color {name: row.color})
                    MERGE (c)-[:HAS_COLOR]->(col)
                    """,
                    rows=batch,
                ).consume()

            # 3. Apply multi-labels (:Unit, :Pilot, :Command, :Base, etc.) safely
            for label, codes in payload.cards_by_label.items():
                if label not in CARD_TYPE_TO_LABEL.values():
                    continue
                session.run(
                    f"UNWIND $codes AS code MATCH (c:Card {{code: code}}) SET c:`{label}`",
                    codes=codes,
                ).consume()

            # 4. Variants & Products
            for batch in _batched(payload.variants):
                session.run(
                    """
                    UNWIND $rows AS row
                    MATCH (c:Card {code: row.cardCode})
                    MERGE (v:CardVariant {id: row.id})
                    SET v.rarity = row.rarity,
                        v.isAltArt = row.isAltArt,
                        v.localImageName = row.imageName,
                        v.imageURL = row.imageURL,
                        v.label = row.label,
                        v.sourceURL = row.sourceURL
                    MERGE (c)-[r:HAS_VARIANT]->(v)
                    SET r.isDefault = row.isDefault
                    """,
                    rows=batch,
                ).consume()

            for batch in _batched(payload.variant_products):
                session.run(
                    """
                    UNWIND $rows AS row
                    MATCH (v:CardVariant {id: row.variantId})
                    MATCH (p:Product {name: row.product})
                    MERGE (v)-[r:APPEARS_IN_PRODUCT]->(p)
                    SET r.isPrimary = row.isPrimary
                    """,
                    rows=batch,
                ).consume()

            # 5. Series, Traits, Referenced Traits, Zones, Keywords, Tokens, PilotIdentity
            for batch in _batched(payload.card_series):
                session.run(
                    "UNWIND $rows AS row MATCH (c:Card {code: row.code}), (s:Series {name: row.series}) "
                    "MERGE (c)-[:FROM_SERIES]->(s)",
                    rows=batch,
                ).consume()

            for batch in _batched(payload.card_traits):
                session.run(
                    "UNWIND $rows AS row MATCH (c:Card {code: row.code}), (t:Trait {name: row.trait}) "
                    "MERGE (c)-[:HAS_TRAIT]->(t)",
                    rows=batch,
                ).consume()

            for batch in _batched(payload.card_referenced_traits):
                session.run(
                    "UNWIND $rows AS row MATCH (c:Card {code: row.code}), (t:Trait {name: row.trait}) "
                    "MERGE (c)-[:REFERENCES_TRAIT]->(t)",
                    rows=batch,
                ).consume()

            for batch in _batched(payload.card_zones):
                session.run(
                    "UNWIND $rows AS row MATCH (c:Card {code: row.code}), (z:Zone {name: row.zone}) "
                    "MERGE (c)-[:DEPLOYABLE_IN]->(z)",
                    rows=batch,
                ).consume()

            for batch in _batched(payload.card_keywords):
                session.run(
                    """
                    UNWIND $rows AS row
                    MATCH (c:Card {code: row.code}), (k:Keyword {name: row.keyword})
                    MERGE (c)-[r:HAS_KEYWORD]->(k)
                    SET r.value = row.value, r.innate = true
                    """,
                    rows=batch,
                ).consume()

            for batch in _batched(payload.card_tokens):
                session.run(
                    "UNWIND $rows AS row MATCH (c:Card {code: row.code}), (t:Card {code: row.tokenCode}) "
                    "MERGE (c)-[:DEPLOYS_TOKEN]->(t)",
                    rows=batch,
                ).consume()

            for batch in _batched(payload.pilot_represents):
                session.run(
                    "UNWIND $rows AS row MATCH (c:Card {code: row.code}), "
                    "(pi:PilotIdentity {normalizedName: row.normalizedName}) "
                    "MERGE (c)-[:REPRESENTS_PILOT]->(pi)",
                    rows=batch,
                ).consume()

            for batch in _batched(payload.link_req_pilots):
                session.run(
                    "UNWIND $rows AS row MATCH (c:Card {code: row.code}), "
                    "(pi:PilotIdentity {normalizedName: row.normalizedName}) "
                    "MERGE (c)-[:REQUIRES_LINK_PILOT]->(pi)",
                    rows=batch,
                ).consume()

            for batch in _batched(payload.link_req_traits):
                session.run(
                    "UNWIND $rows AS row MATCH (c:Card {code: row.code}), (t:Trait {name: row.trait}) "
                    "MERGE (c)-[:REQUIRES_LINK_TRAIT]->(t)",
                    rows=batch,
                ).consume()

            # 6. Preprocessed :Effect nodes + :ACTIVATES_ON -> :Trigger
            for batch in _batched(payload.effects):
                session.run(
                    """
                    UNWIND $rows AS row
                    MATCH (c:Card {code: row.cardCode})
                    MERGE (e:Effect {id: row.id})
                    SET e.cardCode = row.cardCode,
                        e.index = row.index,
                        e.rawDescription = row.rawDescription,
                        e.activationCost = row.activationCost,
                        e.oncePerTurn = row.oncePerTurn,
                        e.isBurstEffect = row.isBurstEffect,
                        e.isMultiplayerScaling = row.isMultiplayerScaling,
                        e.effectHash = row.effectHash
                    MERGE (c)-[r:HAS_EFFECT]->(e)
                    SET r.order = row.index
                    """,
                    rows=batch,
                ).consume()

            for batch in _batched(payload.effect_triggers):
                session.run(
                    """
                    UNWIND $rows AS row
                    MATCH (e:Effect {id: row.effectId}), (tr:Trigger {name: row.trigger})
                    MERGE (e)-[r:ACTIVATES_ON {rawTrigger: row.rawTrigger}]->(tr)
                    SET r.developmentCost = row.developmentCost,
                        r.requiredPilotColor = row.requiredPilotColor,
                        r.requiredPilotTraits = row.requiredPilotTraits,
                        r.requiredPilotMinLv = row.requiredPilotMinLv,
                        r.requiredPilotMaxLv = row.requiredPilotMaxLv
                    """,
                    rows=batch,
                ).consume()

            # 7. Precomputed CR 3-2-6-4 CAN_LINK_WITH & CAN_TRIGGER_PAIR_EFFECT (refresh cleanly)
            session.run("MATCH ()-[r:CAN_LINK_WITH|CAN_TRIGGER_PAIR_EFFECT]->() DELETE r").consume()

            for batch in _batched(payload.can_link_edges, batch_size=1000):
                session.run(
                    """
                    UNWIND $rows AS row
                    MATCH (u:Card {code: row.unitCode}), (p:Card {code: row.pilotCode})
                    MERGE (u)-[r:CAN_LINK_WITH]->(p)
                    SET r.matchType = row.matchType,
                        r.matchedValue = row.matchedValue,
                        r.sameColor = row.sameColor,
                        r.combinedCost = row.combinedCost,
                        r.minPlayableLevel = row.minPlayableLevel
                    """,
                    rows=batch,
                ).consume()

            for batch in _batched(payload.can_trigger_pair_edges, batch_size=1000):
                session.run(
                    """
                    UNWIND $rows AS row
                    MATCH (u:Card {code: row.unitCode}), (p:Card {code: row.pilotCode})
                    MERGE (u)-[r:CAN_TRIGGER_PAIR_EFFECT {reason: row.reason}]->(p)
                    SET r.sameColor = row.sameColor
                    """,
                    rows=batch,
                ).consume()

            stats = IngestStats(
                run_id=run_id,
                cards=len(payload.cards),
                variants=len(payload.variants),
                sets=len(payload.sets),
                series=len(payload.series),
                products=len(payload.products),
                effects=len(payload.effects),
                can_link_edges=len(payload.can_link_edges),
                can_trigger_pair_edges=len(payload.can_trigger_pair_edges),
            )
            session.run(
                """
                MATCH (r:SyncRun {runId: $runId})
                SET r.status = 'completed',
                    r.finishedAt = datetime(),
                    r.cards = $cards,
                    r.variants = $variants,
                    r.effects = $effects,
                    r.canLinkEdges = $canLinkEdges
                """,
                runId=run_id,
                cards=stats.cards,
                variants=stats.variants,
                effects=stats.effects,
                canLinkEdges=stats.can_link_edges,
            ).consume()
            logger.info(
                "Deterministic ingest COMPLETE (run=%s): %d cards, %d variants, %d series, "
                "%d products, %d effects, %d CAN_LINK_WITH, %d CAN_TRIGGER_PAIR_EFFECT",
                run_id,
                stats.cards,
                stats.variants,
                stats.series,
                stats.products,
                stats.effects,
                stats.can_link_edges,
                stats.can_trigger_pair_edges,
            )
            return stats
        except Exception as exc:
            session.run(
                """
                MATCH (r:SyncRun {runId: $runId})
                SET r.status = 'failed',
                    r.finishedAt = datetime(),
                    r.errorSummary = $err
                """,
                runId=run_id,
                err=str(exc)[:1000],
            ).consume()
            raise


def run_deterministic_ingest_from_settings(
    settings: Settings,
    *,
    catalog_path_override: str | None = None,
) -> IngestStats:
    cat_path = (
        settings.resolve_path(settings.catalog_enriched_path)
        if catalog_path_override is None
        else settings.resolve_path(settings.catalog_enriched_path.parent / catalog_path_override)
    )
    doc = EnrichedCatalogDocument.model_validate_json(cat_path.read_text(encoding="utf-8"))
    driver = GraphDatabase.driver(
        settings.neo4j_uri,
        auth=(settings.neo4j_user, settings.neo4j_password),
    )
    try:
        driver.verify_connectivity()
        return ingest_deterministic_to_neo4j(driver, settings, doc)
    finally:
        driver.close()
