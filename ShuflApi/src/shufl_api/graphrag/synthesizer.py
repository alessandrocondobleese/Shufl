"""Grounded GraphRAG synthesizer producing verifiable ES (LatAm Shufl glossary) / EN answers."""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field

from shufl_api.graphrag.retriever import RetrievedContext
from shufl_api.providers.base import LLMProvider

CITED_CODE_RE = re.compile(r"\[([A-Z]{1,4}\d{0,2}-\d{3}|T-\d{3}|R-\d{3})\]")


@dataclass
class GraphRAGAnswer:
    answer: str
    language: str
    intent: str
    citations: list[dict[str, str]] = field(default_factory=list)
    unverified_codes: list[str] = field(default_factory=list)
    context_counts: dict[str, int] = field(default_factory=dict)


SYNTHESIZER_SYSTEM_PROMPT_ES = (
    "Eres el estratega experto de Gundam TCG de Shufl. Responde en español neutro latinoamericano, "
    "claro, directo y accionable.\n"
    "GLOSARIO OBLIGATORIO DE SHUFL:\n"
    "- Usa siempre 'Costo' (nunca 'Coste'), 'Agregar' (nunca 'Añadir'), comillas rectas '\"...\"', "
    "'1°/2°', 'Escudos' con mayúscula.\n"
    "- Mantén en inglés los términos oficiales del juego: Unit, Pilot, Command, Base, EX Resource, "
    "EX Base, Link, Link Unit, Burst, Mulligan, Blocker, Breach, Repair, Suppression, Support, "
    "First Strike, High-Maneuver, AP, HP, Lv., Action, Main, Active, Rest, Refresh (nunca 'Untap').\n"
    "REGLAS ESTRICTAS ANTI-ALUCINACIÓN:\n"
    "1. Usa ÚNICAMENTE las cartas y relaciones presentes en el CONTEXTO DEL GRAFO proporcionado.\n"
    "2. Cita cada carta exactamente como `[CODE] Nombre` (ej. `[EB01-002] Hi-Nu Gundam (EX)`).\n"
    "3. Nunca inventes códigos, stats ni efectos que no aparezcan en el contexto.\n"
    "4. Explica brevemente por qué cada carta conecta (Link CR 3-2-6-4, estado producido/requerido, counter, serie o trait)."
)

SYNTHESIZER_SYSTEM_PROMPT_EN = (
    "You are Shufl's expert Gundam TCG strategist. Respond in clear, actionable English.\n"
    "STRICT ANTI-HALLUCINATION RULES:\n"
    "1. Use ONLY cards and relationships present in the provided GRAPH CONTEXT.\n"
    "2. Cite every card explicitly as `[CODE] Name` (e.g. `[EB01-002] Hi-Nu Gundam (EX)`).\n"
    "3. Never invent card codes, stats, or effects not present in the context.\n"
    "4. Briefly explain the concrete graph connection (CR 3-2-6-4 Link, produced/required state, counter, series, or trait)."
)


def _format_context_for_llm(ctx: RetrievedContext) -> str:
    payload = {
        "intent": ctx.plan.intent,
        "anchored_cards": ctx.anchored_cards[:6],
        "graph_links_cr_3_2_6_4": ctx.graph_links[:10],
        "graph_synergies": ctx.graph_synergies[:12],
        "graph_counters": ctx.graph_counters[:10],
        "series_or_trait_matches": ctx.series_or_trait_matches[:10],
        "semantic_card_matches": [
            {k: v for k, v in row.items() if k != "rawText"} | {"rawText": row["rawText"][:320]}
            for row in ctx.vector_cards[:8]
        ],
        "semantic_effect_matches": ctx.vector_effects[:8],
        "meta_card_cooccurrences_pmi": ctx.meta_cooccurrences[:10],
        "meta_archetypes_core_flex": ctx.meta_archetypes[:5],
    }
    return json.dumps(payload, ensure_ascii=False, indent=2)


async def synthesize_answer(
    *,
    question: str,
    context: RetrievedContext,
    llm: LLMProvider,
) -> GraphRAGAnswer:
    system_prompt = (
        SYNTHESIZER_SYSTEM_PROMPT_ES
        if context.plan.language == "es"
        else SYNTHESIZER_SYSTEM_PROMPT_EN
    )
    user_prompt = (
        f"USER QUESTION:\n{question}\n\n"
        f"GRAPH CONTEXT (Neo4j verified subgraph):\n{_format_context_for_llm(context)}"
    )
    answer_text = await llm.generate_text(
        system_prompt=system_prompt,
        user_prompt=user_prompt,
        temperature=0.2,
    )

    pool = context.cited_codes_pool()
    seen_codes = list(dict.fromkeys(CITED_CODE_RE.findall(answer_text)))
    verified_citations = [
        {"code": code, "name": pool[code]} for code in seen_codes if code in pool
    ]
    unverified = [code for code in seen_codes if code not in pool]

    return GraphRAGAnswer(
        answer=answer_text,
        language=context.plan.language,
        intent=context.plan.intent,
        citations=verified_citations,
        unverified_codes=unverified,
        context_counts={
            "anchored_cards": len(context.anchored_cards),
            "graph_links": len(context.graph_links),
            "graph_synergies": len(context.graph_synergies),
            "graph_counters": len(context.graph_counters),
            "vector_cards": len(context.vector_cards),
            "vector_effects": len(context.vector_effects),
            "series_or_trait_matches": len(context.series_or_trait_matches),
            "meta_cooccurrences": len(context.meta_cooccurrences),
            "meta_archetypes": len(context.meta_archetypes),
        },
    )
