"""Catalog metadata & optional artwork integrity auditor + delta diff reporting."""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from shufl_api.catalog.images import is_valid_image_bytes
from shufl_api.catalog.models import EnrichedCatalogDocument
from shufl_api.catalog.normalizer import (
    CANONICAL_CARD_TYPES,
    INVISIBLE_UNICODE_PATTERN,
    rarity_sort_key,
)

logger = logging.getLogger("shufl_api.catalog.auditor")


@dataclass
class CatalogDiff:
    added_cards: list[str] = field(default_factory=list)
    removed_cards: list[str] = field(default_factory=list)
    modified_cards: list[str] = field(default_factory=list)
    added_variants: int = 0


@dataclass
class AuditReport:
    passed: bool
    total_cards: int
    total_variants: int
    checked_images: int = 0
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)


def load_catalog_fingerprints(path: Path) -> dict[str, tuple[str, int]] | None:
    """Return `{code: (content_hash, variant_count)}` from an existing enriched catalog."""
    if not path.exists():
        return None
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
        return {
            c["code"]: (c.get("content_hash", ""), len(c.get("variants") or []))
            for c in doc.get("cards") or []
        }
    except (OSError, ValueError, KeyError, TypeError):
        return None


def compute_catalog_diff(
    before: dict[str, tuple[str, int]] | None,
    after: dict[str, tuple[str, int]] | None,
) -> CatalogDiff | None:
    if before is None or after is None:
        return None
    added = sorted(set(after.keys()) - set(before.keys()))
    removed = sorted(set(before.keys()) - set(after.keys()))
    modified = sorted(
        code
        for code in (set(after.keys()) & set(before.keys()))
        if before[code][0] != after[code][0]
    )
    added_variants = sum(max(0, after[c][1] - before.get(c, ("", 0))[1]) for c in after)
    return CatalogDiff(
        added_cards=added,
        removed_cards=removed,
        modified_cards=modified,
        added_variants=added_variants,
    )


def audit_enriched_catalog(
    catalog_path: Path,
    *,
    bundle_dir: Path | None = None,
) -> AuditReport:
    """
    Validate metadata integrity of `catalog_enriched.json`.
    When `bundle_dir` is provided, also verifies every variant WebP file on disk.
    """
    errors: list[str] = []
    warnings: list[str] = []

    if not catalog_path.exists():
        return AuditReport(
            passed=False,
            total_cards=0,
            total_variants=0,
            errors=[f"Catalog file not found: {catalog_path}"],
        )

    raw_doc: dict[str, Any] = json.loads(catalog_path.read_text(encoding="utf-8"))
    doc = EnrichedCatalogDocument.model_validate(raw_doc)
    cards = doc.cards

    known_traits = {tr for c in cards for tr in c.traits}
    seen_codes: set[str] = set()
    referenced_images: set[str] = set()
    checked_images = 0

    for card in cards:
        code = card.code
        if not code or code in seen_codes:
            errors.append(f"Duplicate or empty card code: {code!r}")
        seen_codes.add(code)

        if INVISIBLE_UNICODE_PATTERN.search(card.name):
            errors.append(f"{code}: invisible Unicode character in name {card.name!r}")

        unknown_types = [t for t in card.types if t not in CANONICAL_CARD_TYPES]
        if unknown_types:
            errors.append(f"{code}: unknown card types {unknown_types}")

        if code.startswith("T-") and card.section != "tokenEX":
            errors.append(f"{code}: T-* token card must be in section 'tokenEX'")

        if card.keywords and not (set(card.types) & {"UNIT", "UNIT TOKEN"}):
            errors.append(f"{code}: non-Unit card carries combat keywords")

        for tr in card.link.traits:
            if tr not in known_traits:
                errors.append(f"{code}: bogus link trait {tr!r} not in catalog traits")

        for eff in card.effects:
            if INVISIBLE_UNICODE_PATTERN.search(eff.description):
                errors.append(f"{code}: invisible Unicode character in effect description")
            if eff.description.startswith("："):
                errors.append(f"{code}: effect description starts with full-width colon")

        if not card.variants:
            errors.append(f"{code}: card has 0 variants")
        else:
            first_tier = rarity_sort_key(card.variants[0].rarity)[0]
            min_tier = min(rarity_sort_key(v.rarity)[0] for v in card.variants)
            if first_tier != min_tier:
                errors.append(
                    f"{code}: base variant is not first ({[v.rarity for v in card.variants]})"
                )
            for v in card.variants:
                referenced_images.add(v.image_name)
                if bundle_dir is not None:
                    img_path = bundle_dir / v.image_name
                    if not img_path.exists():
                        errors.append(f"{code}: missing image {v.image_name}")
                    elif not is_valid_image_bytes(img_path.read_bytes()[:16]):
                        errors.append(f"{code}: corrupt image header in {v.image_name}")
                    else:
                        checked_images += 1

    if bundle_dir is not None and bundle_dir.is_dir():
        orphans = [
            p.name
            for p in bundle_dir.iterdir()
            if p.is_file() and p.name not in referenced_images
        ]
        if orphans:
            warnings.append(
                f"Bundle contains {len(orphans)} unreferenced image files (e.g. {orphans[:5]})"
            )

    passed = len(errors) == 0
    if passed:
        logger.info(
            "Catalog audit PASSED: %d cards, %d variants%s, 0 issues.",
            len(cards),
            len(referenced_images),
            f", {checked_images} WebP verified" if bundle_dir is not None else "",
        )
    else:
        logger.error("Catalog audit FAILED with %d issue(s):", len(errors))
        for err in errors[:25]:
            logger.error("  - %s", err)

    return AuditReport(
        passed=passed,
        total_cards=len(cards),
        total_variants=len(referenced_images),
        checked_images=checked_images,
        errors=errors,
        warnings=warnings,
    )
