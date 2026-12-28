"""FastAPI application factory with Neo4j lifespan management & health check."""

from __future__ import annotations

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Any

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from neo4j import GraphDatabase

from shufl_api import __version__
from shufl_api.api.routes_admin import router as admin_router
from shufl_api.api.routes_ask import router as ask_router
from shufl_api.api.routes_decks import router as decks_router
from shufl_api.api.routes_graph import router as graph_router
from shufl_api.api.routes_meta import router as meta_router
from shufl_api.config import Settings, get_settings
from shufl_api.pipeline.orchestrator import PipelineOrchestrator


def create_app(settings: Settings | None = None) -> FastAPI:
    cfg = settings or get_settings()

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        app.state.settings = cfg
        app.state.orchestrator = PipelineOrchestrator(cfg)
        driver = GraphDatabase.driver(cfg.neo4j_uri, auth=(cfg.neo4j_user, cfg.neo4j_password))
        app.state.neo4j_driver = driver
        try:
            yield
        finally:
            driver.close()

    app = FastAPI(
        title="ShuflApi — Gundam TCG Knowledge Graph & GraphRAG",
        version=__version__,
        lifespan=lifespan,
    )
    app.add_middleware(
        CORSMiddleware,
        allow_origins=cfg.parsed_cors_origins,
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @app.get("/health", tags=["system"])
    def health() -> dict[str, Any]:
        neo4j_ok = False
        card_count = 0
        try:
            app.state.neo4j_driver.verify_connectivity()
            with app.state.neo4j_driver.session(database=cfg.neo4j_database) as session:
                row = session.run("MATCH (c:Card) RETURN count(c) AS cnt").single()
                card_count = int(row["cnt"]) if row else 0
            neo4j_ok = True
        except Exception as exc:  # noqa: BLE001
            return {
                "status": "degraded",
                "version": __version__,
                "neo4j_connected": False,
                "error": str(exc),
            }

        return {
            "status": "ok" if neo4j_ok else "degraded",
            "version": __version__,
            "neo4j_connected": neo4j_ok,
            "cards_in_graph": card_count,
            "llm_provider": cfg.llm_provider,
            "embedding_provider": cfg.embedding_provider,
        }

    app.include_router(graph_router)
    app.include_router(ask_router)
    app.include_router(admin_router)
    app.include_router(decks_router)
    app.include_router(meta_router)
    return app


app = create_app()
