"""Pydantic models for the enriched canonical Gundam TCG catalog (schemaVersion 2)."""

from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field

DeckSection = Literal["main", "resource", "tokenEX"]


class CardLink(BaseModel):
    pilots: list[str] = Field(default_factory=list)
    traits: list[str] = Field(default_factory=list)

    @property
    def is_empty(self) -> bool:
        return not self.pilots and not self.traits


class CardKeyword(BaseModel):
    name: str
    value: int | None = None


class CardEffect(BaseModel):
    triggers: list[str] = Field(default_factory=list)
    cost: int = 0
    description: str


class EnrichedVariant(BaseModel):
    id: str
    rarity: str = ""
    is_alt_art: bool = False
    image_name: str
    image_url: str | None = None
    label: str | None = None
    products: list[str] = Field(default_factory=list)
    source_url: str | None = None
    image_sha256: str | None = None

    def to_ios_v1(self) -> dict[str, object]:
        out: dict[str, object] = {
            "id": self.id,
            "rarity": self.rarity,
            "imageName": self.image_name,
        }
        if self.label:
            out["label"] = self.label
        if self.source_url:
            out["sourceURL"] = self.source_url
        return out


class EnrichedCard(BaseModel):
    code: str
    set_code: str
    name: str
    section: DeckSection
    cost: int = 0
    level: int = 0
    color: str | None = None
    types: list[str] = Field(default_factory=list)
    ap: int = 0
    hp: int = 0
    traits: list[str] = Field(default_factory=list)
    zone: str | None = None
    zones: list[str] = Field(default_factory=list)
    series: list[str] = Field(default_factory=list)
    pilot_name: str | None = None
    link: CardLink = Field(default_factory=CardLink)
    triggers: list[str] = Field(default_factory=list)
    has_burst: bool = False
    keywords: list[CardKeyword] = Field(default_factory=list)
    token_codes: list[str] = Field(default_factory=list)
    referenced_traits: list[str] = Field(default_factory=list)
    effects: list[CardEffect] = Field(default_factory=list)
    variants: list[EnrichedVariant] = Field(default_factory=list)
    content_hash: str = ""

    def to_ios_v1(self) -> dict[str, object]:
        """Project enriched backend card into strict Shufl iOS `catalog.json` v1 contract."""
        return {
            "code": self.code,
            "setCode": self.set_code,
            "name": self.name,
            "section": self.section,
            "cost": self.cost,
            "level": self.level,
            "color": self.color,
            "types": self.types,
            "ap": self.ap,
            "hp": self.hp,
            "traits": self.traits,
            "zone": self.zone,
            "pilotName": self.pilot_name,
            "link": {"pilots": self.link.pilots, "traits": self.link.traits},
            "triggers": self.triggers,
            "hasBurst": self.has_burst,
            "keywords": [{"name": k.name, "value": k.value} for k in self.keywords],
            "tokenCodes": self.token_codes,
            "referencedTraits": self.referenced_traits,
            "effects": [
                {"triggers": e.triggers, "cost": e.cost, "description": e.description}
                for e in self.effects
            ],
            "variants": [v.to_ios_v1() for v in self.variants],
        }


class EnrichedCatalogDocument(BaseModel):
    schema_version: int = 2
    generated_at: str
    total_cards: int
    total_variants: int
    cards: list[EnrichedCard]

    def to_ios_v1_document(self) -> dict[str, object]:
        return {
            "schemaVersion": 1,
            "cards": [card.to_ios_v1() for card in self.cards],
        }
