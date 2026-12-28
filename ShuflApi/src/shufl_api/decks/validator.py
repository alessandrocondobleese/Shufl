"""Official Gundam TCG deck legality validator & structural deck metrics calculator."""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass, field
from typing import Any

from shufl_api.decks.codec import (
    ResolvedEntry,
    canonical_main_deck_signature,
    deck_signature_sha256,
)

MAIN_DECK_EXACT_SIZE = 50
MAX_COPIES_PER_CODE = 4
MAX_DISTINCT_COLORS = 2
VALID_RESOURCE_DECK_SIZES = (0, 10)


@dataclass
class DeckMetrics:
    canonical_text: str
    signature: str
    main_count: int
    resource_count: int
    colors: list[str]
    avg_cost: float
    avg_level: float
    unit_count: int
    pilot_count: int
    command_count: int
    base_count: int
    burst_count: int


@dataclass
class DeckValidationResult:
    is_legal: bool
    errors: list[str] = field(default_factory=list)
    metrics: DeckMetrics | None = None


def _get_field(card: Any, key: str, default: Any = None) -> Any:
    if isinstance(card, Mapping):
        return card.get(key, default)
    return getattr(card, key, default)


def validate_deck_entries(
    entries: list[ResolvedEntry],
    card_index: Mapping[str, Any],
) -> DeckValidationResult:
    """
    Validate Gundam TCG deck construction rules:
    - Main Deck == 50 cards
    - Max 4 copies per `cardCode` (Main Deck)
    - Max 2 distinct colors (excluding Colorless / None)
    - Resource Deck == 0 or 10 cards
    """
    errors: list[str] = []

    main_counts_by_code: dict[str, int] = {}
    resource_count = 0
    colors_set: set[str] = set()

    cost_sum = 0
    level_sum = 0
    unit_count = 0
    pilot_count = 0
    command_count = 0
    base_count = 0
    burst_count = 0

    for entry in entries:
        card = card_index.get(entry.code)
        if card is None:
            errors.append(f"Unknown card code: {entry.code}")
            continue

        if entry.section == "resource":
            resource_count += entry.quantity
            continue
        if entry.section != "main":
            continue

        main_counts_by_code[entry.code] = main_counts_by_code.get(entry.code, 0) + entry.quantity

        color = _get_field(card, "color")
        if color and color != "Colorless":
            colors_set.add(color)

        cost_sum += int(_get_field(card, "cost", 0)) * entry.quantity
        level_sum += int(_get_field(card, "level", 0)) * entry.quantity

        types = set(_get_field(card, "types", []))
        if "UNIT" in types:
            unit_count += entry.quantity
        if "PILOT" in types:
            pilot_count += entry.quantity
        if "COMMAND" in types:
            command_count += entry.quantity
        if "BASE" in types:
            base_count += entry.quantity
        if _get_field(card, "has_burst", False) or _get_field(card, "hasBurst", False):
            burst_count += entry.quantity

    main_count = sum(main_counts_by_code.values())
    if main_count != MAIN_DECK_EXACT_SIZE:
        errors.append(
            f"Main Deck must contain exactly {MAIN_DECK_EXACT_SIZE} cards (found {main_count})."
        )

    over_limit = sorted(
        f"{code} ({qty})" for code, qty in main_counts_by_code.items() if qty > MAX_COPIES_PER_CODE
    )
    if over_limit:
        errors.append(
            f"Max {MAX_COPIES_PER_CODE} copies per cardCode exceeded: {', '.join(over_limit)}."
        )

    colors = sorted(colors_set)
    if len(colors) > MAX_DISTINCT_COLORS:
        errors.append(
            f"Main Deck allows at most {MAX_DISTINCT_COLORS} colors (found {', '.join(colors)})."
        )

    if resource_count not in VALID_RESOURCE_DECK_SIZES:
        errors.append(
            f"Resource Deck must contain 0 or 10 cards (found {resource_count})."
        )

    canonical_text = canonical_main_deck_signature(entries)
    signature = deck_signature_sha256(canonical_text)
    safe_main = max(main_count, 1)

    metrics = DeckMetrics(
        canonical_text=canonical_text,
        signature=signature,
        main_count=main_count,
        resource_count=resource_count,
        colors=colors,
        avg_cost=round(cost_sum / safe_main, 2),
        avg_level=round(level_sum / safe_main, 2),
        unit_count=unit_count,
        pilot_count=pilot_count,
        command_count=command_count,
        base_count=base_count,
        burst_count=burst_count,
    )
    return DeckValidationResult(is_legal=len(errors) == 0, errors=errors, metrics=metrics)
