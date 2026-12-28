"""Tolerant Gundam TCG decklist parser (parity with Shufl iOS `DeckListCodec.swift`)."""

from __future__ import annotations

import hashlib
import re
from collections.abc import Mapping
from dataclasses import dataclass, field
from typing import Any

# Matches "4 GD01-001", "4x GD01-001", "4xGD01-001", "4 GD01-001_p1", "4 GD01-001+"
QTY_FIRST_RE = re.compile(
    r"^\s*(\d{1,3})(?:\s*[xX×]\s*|\s+)([A-Za-z0-9]+-\d+)(?:_[A-Za-z0-9]+|-P|\+)?(?=\s|$|[(\[,])"
)
# Matches "GD01-001 x4", "GD01-001 4", "GD01-001_p1 x4"
CODE_FIRST_RE = re.compile(
    r"^\s*([A-Za-z0-9]+-\d+)(?:_[A-Za-z0-9]+|-P|\+)?(?:\s*[xX×]\s*|\s+)(\d{1,3})\b"
)
SECTION_HEADER_RE = re.compile(
    r"^(?:main(?:\s+deck)?|resource(?:\s+deck)?|tokens?(?:\s*(?:/|&)\s*ex)?|"
    r"ex\s+cards?|units?|pilots?|commands?|bases?)(?:\s*[:\-])?(?:\s*(?:\(\d+\)|\d+))?$",
    re.IGNORECASE,
)


@dataclass(frozen=True)
class ResolvedEntry:
    code: str
    quantity: int
    section: str  # "main" | "resource" | "tokenEX"


@dataclass
class ParsedDeckList:
    entries: list[ResolvedEntry] = field(default_factory=list)
    unknown_lines: list[str] = field(default_factory=list)
    suggested_name: str | None = None


def canonical_main_deck_signature(entries: list[ResolvedEntry]) -> str:
    """
    Exact parity with Shufl iOS `Deck.canonicalMainDeckSignature`:
    sorted `CODE:QTY` joined by `|` over Main Deck entries only (ignoring art variants).
    """
    counts: dict[str, int] = {}
    for entry in entries:
        if entry.section == "main" and entry.quantity > 0:
            counts[entry.code] = counts.get(entry.code, 0) + entry.quantity
    return "|".join(f"{code}:{counts[code]}" for code in sorted(counts.keys()))


def deck_signature_sha256(canonical_text: str) -> str:
    return hashlib.sha256(canonical_text.encode("utf-8")).hexdigest()


def parse_decklist_text(
    raw_text: str,
    card_index: Mapping[str, Any],
) -> ParsedDeckList:
    """
    Parse TCG+ / Exburst / Discord / plain-text Gundam TCG decklists against a catalog lookup.
    `card_index` maps uppercase `cardCode` to an object/dict containing `.section` or `['section']`.
    """
    totals: dict[tuple[str, str], int] = {}
    unknown_lines: list[str] = []
    suggested_name: str | None = None

    for raw_line in raw_text.splitlines():
        trimmed = raw_line.strip()
        if not trimmed:
            continue

        if trimmed.startswith(("//", "#")):
            header = trimmed.lstrip("/#").strip()
            if header and not SECTION_HEADER_RE.match(header) and suggested_name is None:
                suggested_name = header
            continue

        if SECTION_HEADER_RE.match(trimmed):
            continue

        parsed_code: str | None = None
        parsed_qty: int | None = None

        m1 = QTY_FIRST_RE.match(trimmed)
        if m1:
            parsed_qty = int(m1.group(1))
            parsed_code = m1.group(2).upper()
        else:
            m2 = CODE_FIRST_RE.match(trimmed)
            if m2:
                parsed_code = m2.group(1).upper()
                parsed_qty = int(m2.group(2))

        if not parsed_code or not parsed_qty or parsed_qty <= 0:
            unknown_lines.append(trimmed)
            continue

        card_meta = card_index.get(parsed_code)
        if card_meta is None:
            unknown_lines.append(trimmed)
            continue

        section = (
            card_meta["section"]
            if isinstance(card_meta, Mapping)
            else getattr(card_meta, "section", "main")
        )
        key = (section, parsed_code)
        totals[key] = min(999, totals.get(key, 0) + min(parsed_qty, 99))

    entries = [
        ResolvedEntry(code=code, quantity=qty, section=section)
        for (section, code), qty in sorted(totals.items())
    ]
    return ParsedDeckList(
        entries=entries,
        unknown_lines=unknown_lines,
        suggested_name=suggested_name,
    )
