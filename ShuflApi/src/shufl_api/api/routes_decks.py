"""FastAPI Layer v2 routes: Deck import, Tournament batch import, Match telemetry & Hybrid Recommender."""

from __future__ import annotations

from dataclasses import asdict
from typing import Annotated, Any

from fastapi import APIRouter, Header, HTTPException, Request
from pydantic import BaseModel, Field

from shufl_api.decks.models import (
    DeckCardEntry,
    DeckImportRequest,
    TelemetryUploadRequest,
    TournamentImportRequest,
)
from shufl_api.decks.repository import (
    import_tournament_batch,
    ingest_telemetry_matches,
    upsert_deck_version,
)
from shufl_api.meta.recommender import recommend_for_deck

router = APIRouter(prefix="/v2", tags=["decks-v2"])


class DeckRecommendRequest(BaseModel):
    cards: list[DeckCardEntry] = Field(min_length=1, max_length=60)
    format_code: str = "STANDARD"
    limit: int = Field(default=15, ge=1, le=40)


def _check_admin(request: Request, x_admin_key: str | None) -> None:
    expected = request.app.state.settings.admin_api_key
    if not expected or x_admin_key != expected:
        raise HTTPException(status_code=401, detail="Invalid or missing X-Admin-Key")


@router.post("/decks/import")
def import_deck(body: DeckImportRequest, request: Request) -> dict[str, Any]:
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    stored = upsert_deck_version(driver, db, body)
    return {
        "deck_id": stored.deck_id,
        "version_id": stored.version_id,
        "signature": stored.signature,
        "name": stored.name,
        "format_code": stored.format_code,
        "is_legal": stored.validation.is_legal,
        "validation_errors": stored.validation.errors,
        "metrics": asdict(stored.validation.metrics) if stored.validation.metrics else None,
        "unknown_lines": stored.unknown_lines,
        "link_pair_count": stored.link_pair_count,
        "matched_archetype": stored.matched_archetype,
    }


@router.post("/tournaments/import")
def import_tournament(
    body: TournamentImportRequest,
    request: Request,
    x_admin_key: Annotated[str | None, Header()] = None,
) -> dict[str, Any]:
    _check_admin(request, x_admin_key)
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    return import_tournament_batch(driver, db, body)


@router.post("/telemetry/matches")
def upload_match_telemetry(body: TelemetryUploadRequest, request: Request) -> dict[str, Any]:
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    return ingest_telemetry_matches(driver, db, body)


@router.post("/decks/recommend")
def recommend_deck_additions(body: DeckRecommendRequest, request: Request) -> dict[str, Any]:
    driver = request.app.state.neo4j_driver
    db = request.app.state.settings.neo4j_database
    qty_map: dict[str, int] = {}
    for item in body.cards:
        code = item.code.strip().upper()
        qty_map[code] = qty_map.get(code, 0) + item.quantity
    return recommend_for_deck(
        driver,
        db,
        card_quantities=qty_map,
        format_code=body.format_code,
        limit=body.limit,
    )
