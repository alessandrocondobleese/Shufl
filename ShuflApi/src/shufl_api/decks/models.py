"""Pydantic v2 contracts for Layer v2 Decks, Tournaments & iOS-compatible Match Telemetry."""

from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field, model_validator

DeckVisibility = Literal["private", "unlisted", "public"]
DeckSource = Literal["user", "tournament", "community"]
TournamentTier = Literal["locals", "regional", "national", "world", "online"]
MatchOutcome = Literal["win", "loss", "draw"]
TurnOrder = Literal["first", "second"]
MatchContext = Literal["casual", "locals", "tournament", "testing"]
DecidingFactor = Literal[
    "curved_out",
    "link_snowball",
    "burst_swing",
    "bricked",
    "misplay",
    "tech_card",
]


class DeckCardEntry(BaseModel):
    code: str
    quantity: int = Field(ge=1, le=50)
    section: Literal["main", "resource", "tokenEX"] | None = None


class DeckImportRequest(BaseModel):
    name: str | None = None
    deck_id: str | None = None
    player_id: str | None = None
    player_handle: str | None = None
    format_code: str = "STANDARD"
    visibility: DeckVisibility = "private"
    source: DeckSource = "user"
    share_for_meta: bool = False
    version_number: int = Field(default=1, ge=1)
    previous_version_id: str | None = None
    label: str = ""
    change_note: str = ""
    notes: str = ""
    external_url: str | None = None
    raw_text: str | None = None
    cards: list[DeckCardEntry] | None = None

    @model_validator(mode="after")
    def require_raw_text_or_cards(self) -> DeckImportRequest:
        if not self.raw_text and not self.cards:
            raise ValueError("Provide either `raw_text` or `cards`.")
        return self


class TournamentEntryInput(BaseModel):
    player_handle: str = "Anonymous"
    placement: int | None = Field(default=None, ge=1)
    top_cut: bool = False
    wins: int = Field(default=0, ge=0)
    losses: int = Field(default=0, ge=0)
    draws: int = Field(default=0, ge=0)
    declared_archetype: str | None = None
    deck_name: str | None = None
    raw_text: str | None = None
    cards: list[DeckCardEntry] | None = None

    @model_validator(mode="after")
    def require_deck_payload(self) -> TournamentEntryInput:
        if not self.raw_text and not self.cards:
            raise ValueError("Each tournament entry requires `raw_text` or `cards`.")
        return self


class TournamentImportRequest(BaseModel):
    tournament_id: str | None = None
    name: str = Field(min_length=2, max_length=200)
    format_code: str = "STANDARD"
    tier: TournamentTier = "locals"
    location: str = ""
    player_count: int | None = Field(default=None, ge=2)
    date: str  # ISO date YYYY-MM-DD
    source_url: str | None = None
    entries: list[TournamentEntryInput] = Field(min_length=1, max_length=512)


class MatchSessionInput(BaseModel):
    session_id: str
    name: str = ""
    context: MatchContext = "locals"
    location: str = ""
    date: str  # ISO datetime


class MatchRecordInput(BaseModel):
    match_id: str
    deck_version_id: str | None = None
    deck_signature: str | None = None
    session_id: str | None = None
    outcome: MatchOutcome
    turn_order: TurnOrder
    opponent_colors: list[str] = Field(default_factory=list, max_length=2)
    opponent_archetype: str = ""
    did_mulligan: bool = False
    context: MatchContext = "casual"
    key_card_code: str | None = None
    turn_count: int | None = Field(default=None, ge=1, le=50)
    deciding_factor: DecidingFactor | None = None
    is_rules_dispute: bool = False
    rules_dispute_reason: str = ""
    played_at: str  # ISO datetime


class TelemetryUploadRequest(BaseModel):
    player_id: str = Field(min_length=4, max_length=128)
    player_handle: str | None = None
    share_for_meta: bool = True
    sessions: list[MatchSessionInput] = Field(default_factory=list)
    matches: list[MatchRecordInput] = Field(min_length=1, max_length=500)
