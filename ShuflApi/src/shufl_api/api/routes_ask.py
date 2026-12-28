"""GraphRAG `/ask` endpoint combining Neo4j hybrid retrieval with cited LLM synthesis."""

from __future__ import annotations

from dataclasses import asdict
from typing import Any

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from shufl_api.graphrag.retriever import GraphRAGRetriever
from shufl_api.graphrag.synthesizer import synthesize_answer
from shufl_api.providers.factory import create_embedding_provider, create_llm_provider

router = APIRouter(tags=["graphrag"])


class AskRequest(BaseModel):
    question: str = Field(min_length=3, max_length=1000)
    deck_colors: list[str] | None = Field(default=None, max_length=2)
    top_k: int = Field(default=10, ge=3, le=25)


@router.post("/ask")
async def ask_graphrag(body: AskRequest, request: Request) -> dict[str, Any]:
    settings = request.app.state.settings
    driver = request.app.state.neo4j_driver

    llm = create_llm_provider(settings)
    embedder = create_embedding_provider(settings)
    try:
        retriever = GraphRAGRetriever(
            driver=driver,
            settings=settings,
            llm=llm,
            embedder=embedder,
        )
        ctx = await retriever.retrieve(
            body.question,
            deck_colors=body.deck_colors,
            top_k=body.top_k,
        )
        result = await synthesize_answer(question=body.question, context=ctx, llm=llm)
        return asdict(result)
    finally:
        await llm.aclose()
        await embedder.aclose()
