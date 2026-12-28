"""Hybrid Neo4j GraphRAG retriever combining exact anchors, verified Cypher templates & vectors."""

from __future__ import annotations

import logging
import re
from dataclasses import dataclass, field
from typing import Any, Literal

from neo4j import Driver
from pydantic import BaseModel, Field

from shufl_api.config import Settings
from shufl_api.providers.base import EmbeddingProvider, LLMProvider

logger = logging.getLogger("shufl_api.graphrag.retriever")

CARD_CODE_RE = re.compile(r"\b([A-Z]{1,4}\d{0,2}-\d{3}|T-\d{3}|R-\d{3})\b")


class QueryPlan(BaseModel):
    language: Literal["es", "en"] = "es"
    intent: Literal[
        "synergy",
        "counter",
        "link_lookup",
        "substitute",
        "deck_gap",
        "series_theme",
        "meta_overview",
        "open_question",
    ] = "open_question"
    card_mentions: list[str] = Field(default_factory=list)
    colors: list[str] = Field(default_factory=list)
    traits: list[str] = Field(default_factory=list)
    series: list[str] = Field(default_factory=list)
    keywords: list[str] = Field(default_factory=list)
    max_level: int | None = None
    max_cost: int | None = None
    english_search_query: str = Field(
        default="",
        description="Concise English search query for semantic vector search over Gundam TCG cards/effects.",
    )


PLANNER_SYSTEM_PROMPT = (
    "You are a query planner for a Gundam TCG Neo4j Knowledge Graph.\n"
    "Analyze the user's question (in Spanish or English) and output structured filters:\n"
    "- `language`: 'es' if the user wrote in Spanish, otherwise 'en'.\n"
    "- `intent`: synergy (combos/enablers/payoffs), counter (techs against a threat/keyword), "
    "link_lookup (Link/Pair partners), substitute (similar cards/replacements), "
    "deck_gap (deck building advice), series_theme (anime/series cards), or open_question.\n"
    "- `card_mentions`: exact card codes (like EB01-002) or card/character names mentioned.\n"
    "- `colors`: canonical colors among Blue, Green, White, Red, Purple.\n"
    "- `traits`: Gundam TCG traits mentioned (e.g. G Generation, Zeon, White Base Team, Newtype, CB).\n"
    "- `series`: Gundam anime series mentioned (e.g. Gundam Unicorn, SEED, Wing, Iron-Blooded Orphans).\n"
    "- `keywords`: official keywords among Blocker, Breach, Repair, Suppression, High-Maneuver, Support, First Strike.\n"
    "- `english_search_query`: rewrite the mechanical goal in clear English for semantic retrieval."
)


@dataclass
class RetrievedContext:
    plan: QueryPlan
    anchored_cards: list[dict[str, Any]] = field(default_factory=list)
    graph_synergies: list[dict[str, Any]] = field(default_factory=list)
    graph_counters: list[dict[str, Any]] = field(default_factory=list)
    graph_links: list[dict[str, Any]] = field(default_factory=list)
    vector_cards: list[dict[str, Any]] = field(default_factory=list)
    vector_effects: list[dict[str, Any]] = field(default_factory=list)
    series_or_trait_matches: list[dict[str, Any]] = field(default_factory=list)
    meta_cooccurrences: list[dict[str, Any]] = field(default_factory=list)
    meta_archetypes: list[dict[str, Any]] = field(default_factory=list)

    def cited_codes_pool(self) -> dict[str, str]:
        """Map of `{cardCode: cardName}` for every card present in the retrieved subgraph."""
        pool: dict[str, str] = {}
        for bucket in (
            self.anchored_cards,
            self.vector_cards,
            self.series_or_trait_matches,
        ):
            for row in bucket:
                if row.get("code") and row.get("name"):
                    pool[row["code"]] = row["name"]
        for row in self.vector_effects:
            if row.get("cardCode") and row.get("cardName"):
                pool[row["cardCode"]] = row["cardName"]
        for bucket in (self.graph_synergies, self.graph_counters, self.graph_links):
            for row in bucket:
                for ck, nk in (
                    ("sourceCode", "sourceName"),
                    ("targetCode", "targetName"),
                    ("unitCode", "unitName"),
                    ("pilotCode", "pilotName"),
                ):
                    if row.get(ck) and row.get(nk):
                        pool[row[ck]] = row[nk]
        for row in self.meta_cooccurrences:
            if row.get("sourceCode") and row.get("sourceName"):
                pool[row["sourceCode"]] = row["sourceName"]
            if row.get("coCode") and row.get("coName"):
                pool[row["coCode"]] = row["coName"]
        for arch in self.meta_archetypes:
            for card in arch.get("coreCards") or []:
                if card.get("code") and card.get("name"):
                    pool[card["code"]] = card["name"]
        return pool


class GraphRAGRetriever:
    def __init__(
        self,
        *,
        driver: Driver,
        settings: Settings,
        llm: LLMProvider,
        embedder: EmbeddingProvider,
    ) -> None:
        self._driver = driver
        self._settings = settings
        self._llm = llm
        self._embedder = embedder

    async def plan_query(self, question: str) -> QueryPlan:
        explicit_codes = CARD_CODE_RE.findall(question.upper())
        try:
            plan = await self._llm.generate_structured(
                system_prompt=PLANNER_SYSTEM_PROMPT,
                user_prompt=question,
                schema=QueryPlan,
                temperature=0.0,
            )
        except (RuntimeError, ValueError, OSError) as exc:
            logger.warning("Query planner fallback due to error: %s", exc)
            plan = QueryPlan(
                language="es" if any(w in question.lower() for w in ("qué", "cuál", "como", "cómo", "mazo", "cartas")) else "en",
                intent="open_question",
                card_mentions=explicit_codes,
                english_search_query=question,
            )
        for code in explicit_codes:
            if code not in plan.card_mentions:
                plan.card_mentions.insert(0, code)
        if not plan.english_search_query:
            plan.english_search_query = question
        return plan

    async def retrieve(
        self,
        question: str,
        *,
        deck_colors: list[str] | None = None,
        top_k: int = 10,
    ) -> RetrievedContext:
        plan = await self.plan_query(question)
        allowed_colors = deck_colors or plan.colors
        ctx = RetrievedContext(plan=plan)

        # 1. Embed query for hybrid vector search
        query_vectors = await self._embedder.embed_texts(
            [plan.english_search_query], task_type="RETRIEVAL_QUERY"
        )
        query_vec = query_vectors[0] if query_vectors else None

        with self._driver.session(database=self._settings.neo4j_database) as session:
            # 2. Anchor mentioned cards (exact code or Full-Text lookup)
            anchored_codes: list[str] = []
            for mention in plan.card_mentions[:5]:
                rows = [
                    dict(r)
                    for r in session.run(
                        """
                        MATCH (c:Card)
                        WHERE toUpper(c.code) = toUpper($m) OR toLower(c.name) CONTAINS toLower($m)
                           OR toLower(coalesce(c.pilotName, '')) CONTAINS toLower($m)
                        OPTIONAL MATCH (c)-[:HAS_TRAIT]->(t:Trait)
                        OPTIONAL MATCH (c)-[:HAS_KEYWORD]->(k:Keyword)
                        OPTIONAL MATCH (c)-[:FROM_SERIES]->(s:Series)
                        RETURN c.code AS code, c.name AS name, c.color AS color, c.level AS level,
                               c.cost AS cost, c.ap AS ap, c.hp AS hp, c.types AS types,
                               c.rawText AS rawText,
                               collect(DISTINCT t.name) AS traits,
                               collect(DISTINCT k.name) AS keywords,
                               collect(DISTINCT s.name) AS series
                        LIMIT 4
                        """,
                        m=mention,
                    )
                ]
                for r in rows:
                    if r["code"] not in anchored_codes:
                        anchored_codes.append(r["code"])
                        ctx.anchored_cards.append(r)

            # 3. Multi-hop graph expansion around anchored cards
            if anchored_codes:
                ctx.graph_links = [
                    dict(r)
                    for r in session.run(
                        """
                        MATCH (u:Card)-[l:CAN_LINK_WITH]->(p:Card)
                        WHERE (u.code IN $codes OR p.code IN $codes)
                          AND ($colors = [] OR u.color IN $colors OR p.color IN $colors)
                        RETURN u.code AS unitCode, u.name AS unitName, u.color AS unitColor,
                               u.level AS unitLv, u.cost AS unitCost,
                               p.code AS pilotCode, p.name AS pilotName, p.color AS pilotColor,
                               p.level AS pilotLv, p.cost AS pilotCost,
                               l.matchType AS matchType, l.matchedValue AS matchedValue,
                               l.sameColor AS sameColor
                        ORDER BY l.sameColor DESC, u.level ASC
                        LIMIT $k
                        """,
                        codes=anchored_codes,
                        colors=allowed_colors,
                        k=top_k,
                    )
                ]

                ctx.graph_synergies = [
                    dict(r)
                    for r in session.run(
                        """
                        MATCH (a:Card)-[s:SYNERGIZES_WITH]->(b:Card)
                        WHERE (a.code IN $codes OR b.code IN $codes)
                          AND ($colors = [] OR (a.color IN $colors AND b.color IN $colors)
                               OR a.color = 'Colorless' OR b.color = 'Colorless')
                        RETURN a.code AS sourceCode, a.name AS sourceName, a.color AS sourceColor,
                               b.code AS targetCode, b.name AS targetName, b.color AS targetColor,
                               s.kind AS kind, s.via AS via, s.score AS score, s.reason AS reason
                        ORDER BY s.score DESC
                        LIMIT $k
                        """,
                        codes=anchored_codes,
                        colors=allowed_colors,
                        k=top_k + 4,
                    )
                ]

                ctx.graph_counters = [
                    dict(r)
                    for r in session.run(
                        """
                        MATCH (a:Card)-[c:COUNTERS]->(b:Card)
                        WHERE (a.code IN $codes OR b.code IN $codes)
                          AND ($colors = [] OR a.color IN $colors)
                        RETURN a.code AS sourceCode, a.name AS sourceName, a.color AS sourceColor,
                               b.code AS targetCode, b.name AS targetName, b.color AS targetColor,
                               c.kind AS kind, c.via AS via, c.detail AS detail
                        LIMIT $k
                        """,
                        codes=anchored_codes,
                        colors=allowed_colors,
                        k=top_k,
                    )
                ]

                # Layer v2: statistical meta co-occurrences for anchored cards
                ctx.meta_cooccurrences = [
                    dict(r)
                    for r in session.run(
                        """
                        MATCH (a:Card)-[co:CO_OCCURS_WITH]-(b:Card)
                        WHERE a.code IN $codes
                          AND ($colors = [] OR b.color IN $colors OR b.color = 'Colorless')
                        RETURN a.code AS sourceCode, a.name AS sourceName,
                               b.code AS coCode, b.name AS coName, b.color AS coColor,
                               co.format AS format, co.npmi AS npmi,
                               co.supportRate AS supportRate, co.coDeckCount AS coDeckCount
                        ORDER BY co.npmi DESC, co.supportRate DESC
                        LIMIT $k
                        """,
                        codes=anchored_codes,
                        colors=allowed_colors,
                        k=top_k,
                    )
                ]

            # Layer v2: Competitive Archetype & Core/Flex Slot context
            ctx.meta_archetypes = [
                dict(r)
                for r in session.run(
                    """
                    MATCH (a:Archetype)
                    WHERE ($colors = [] OR any(col IN $colors WHERE col IN a.colors))
                       OR ($codes <> [] AND EXISTS {
                           MATCH (a)-[:SLOT_PROFILE]->(c:Card) WHERE c.code IN $codes
                       })
                    OPTIONAL MATCH (a)-[sp:SLOT_PROFILE]->(c:Card)
                    WHERE sp.slotType IN ['core', 'staple', 'flex']
                    WITH a, c, sp
                    ORDER BY sp.inclusionRate DESC
                    WITH a, collect({
                        code: c.code,
                        name: c.name,
                        slotType: sp.slotType,
                        inclusionRate: sp.inclusionRate,
                        avgCopies: sp.avgCopies
                    })[0..8] AS coreCards
                    RETURN a.slug AS slug, a.name AS name, a.formatCode AS formatCode,
                           a.colors AS colors, a.playstyle AS playstyle,
                           a.metaShare AS metaShare, a.deckListCount AS deckListCount,
                           coreCards
                    ORDER BY a.metaShare DESC
                    LIMIT 5
                    """,
                    colors=allowed_colors,
                    codes=anchored_codes,
                )
            ]

            # 4. Keyword / Counter / Series / Trait direct structural queries when mentioned
            if plan.keywords and plan.intent == "counter":
                ctx.graph_counters.extend(
                    dict(r)
                    for r in session.run(
                        """
                        MATCH (a:Card)-[:HAS_EFFECT]->(e:Effect)-[ck:COUNTERS_KEYWORD]->(k:Keyword)
                        WHERE k.name IN $kws
                          AND ($colors = [] OR a.color IN $colors)
                        RETURN a.code AS sourceCode, a.name AS sourceName, a.color AS sourceColor,
                               k.name AS via, ck.mechanism AS mechanism,
                               e.rawDescription AS detail, 'keyword_counter' AS kind
                        LIMIT $k
                        """,
                        kws=plan.keywords,
                        colors=allowed_colors,
                        k=top_k,
                    )
                )

            if plan.series or plan.traits:
                ctx.series_or_trait_matches = [
                    dict(r)
                    for r in session.run(
                        """
                        MATCH (c:Card)
                        WHERE c.section = 'main'
                          AND ($colors = [] OR c.color IN $colors)
                          AND ($maxLv IS NULL OR c.level <= $maxLv)
                          AND ($maxCost IS NULL OR c.cost <= $maxCost)
                          AND (
                            ($series <> [] AND EXISTS {
                                MATCH (c)-[:FROM_SERIES]->(s:Series)
                                WHERE any(q IN $series WHERE toLower(s.name) CONTAINS toLower(q))
                            })
                            OR
                            ($traits <> [] AND EXISTS {
                                MATCH (c)-[:HAS_TRAIT|REFERENCES_TRAIT]->(t:Trait)
                                WHERE any(q IN $traits WHERE toLower(t.name) CONTAINS toLower(q))
                            })
                          )
                        RETURN c.code AS code, c.name AS name, c.color AS color,
                               c.level AS level, c.cost AS cost, c.ap AS ap, c.hp AS hp,
                               c.types AS types, c.rawText AS rawText
                        ORDER BY c.level ASC, c.cost ASC
                        LIMIT $k
                        """,
                        colors=allowed_colors,
                        maxLv=plan.max_level,
                        maxCost=plan.max_cost,
                        series=plan.series,
                        traits=plan.traits,
                        k=top_k,
                    )
                ]

            # 5. Native Neo4j Vector Search over :Card and :Effect
            if query_vec is not None:
                ctx.vector_cards = [
                    dict(r)
                    for r in session.run(
                        """
                        CALL db.index.vector.queryNodes('card_embedding_idx', $k, $vec)
                        YIELD node AS c, score
                        WHERE c.section = 'main'
                          AND ($colors = [] OR c.color IN $colors OR c.color = 'Colorless')
                          AND ($maxLv IS NULL OR c.level <= $maxLv)
                          AND ($maxCost IS NULL OR c.cost <= $maxCost)
                        RETURN c.code AS code, c.name AS name, c.color AS color,
                               c.level AS level, c.cost AS cost, c.ap AS ap, c.hp AS hp,
                               c.types AS types, c.rawText AS rawText, round(score, 4) AS score
                        ORDER BY score DESC
                        LIMIT $k
                        """,
                        k=top_k,
                        vec=query_vec,
                        colors=allowed_colors,
                        maxLv=plan.max_level,
                        maxCost=plan.max_cost,
                    )
                ]

                ctx.vector_effects = [
                    dict(r)
                    for r in session.run(
                        """
                        CALL db.index.vector.queryNodes('effect_embedding_idx', $k, $vec)
                        YIELD node AS e, score
                        MATCH (c:Card)-[:HAS_EFFECT]->(e)
                        WHERE c.section = 'main'
                          AND ($colors = [] OR c.color IN $colors OR c.color = 'Colorless')
                          AND ($maxLv IS NULL OR c.level <= $maxLv)
                          AND ($maxCost IS NULL OR c.cost <= $maxCost)
                        RETURN c.code AS cardCode, c.name AS cardName, c.color AS color,
                               c.level AS level, c.cost AS cost,
                               e.rawDescription AS effectText, e.summary AS summary,
                               round(score, 4) AS score
                        ORDER BY score DESC
                        LIMIT $k
                        """,
                        k=top_k,
                        vec=query_vec,
                        colors=allowed_colors,
                        maxLv=plan.max_level,
                        maxCost=plan.max_cost,
                    )
                ]

        return ctx
