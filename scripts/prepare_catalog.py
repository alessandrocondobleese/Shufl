#!/usr/bin/env python3
"""
Normalize raw Gundam TCG card JSON + WebP artwork into Shufl's canonical app bundle:
  - shufl/Resources/catalog.json
  - shufl/Resources/CardImages.bundle/{code}-{variantIndex}.webp

Usage:
  python3 scripts/prepare_catalog.py \
      --input-json transformed_cards.json \
      --input-images images \
      --output-json shufl/Resources/catalog.json \
      --output-bundle shufl/Resources/CardImages.bundle
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import sys
from pathlib import Path

KNOWN_KEYWORDS = {
    "Blocker",
    "High-Maneuver",
    "Breach",
    "First Strike",
    "Repair",
    "Suppression",
    "Support",
}

KEYWORD_PATTERN = re.compile(r"<([A-Za-z][A-Za-z\- ]+?)(?:\s+(\d+))?>")
BRACKET_NAME_PATTERN = re.compile(r"\[([^\]]+)\]")
PAREN_TRAIT_PATTERN = re.compile(r"\(([^()]+)\)")
TOKEN_DEPLOY_PATTERN = re.compile(r"\[([^\]]+)\]\((?:[^()]|\([^()]*\))*\)\s*Unit tokens?", re.IGNORECASE)


def normalize_key(text: str) -> str:
    return re.sub(r"\s+", " ", text.strip()).casefold()


def rarity_sort_key(rarity: str) -> tuple[int, int, str]:
    """Ensure base rarities (C, U, R, LR) always appear before alt-arts (+, ++, LK*) and promos (P)."""
    cleaned = rarity.strip().upper()
    plus_count = cleaned.count("+")
    is_promo = cleaned.startswith("P")
    is_link_special = cleaned.startswith("LK")
    if plus_count == 0 and not is_promo and not is_link_special:
        tier = 0
    elif plus_count > 0 and not is_promo and not is_link_special:
        tier = 1
    elif is_link_special:
        tier = 2
    else:
        tier = 3
    return (tier, plus_count, cleaned)


def infer_section(types: list[str]) -> str:
    type_set = set(types)
    if "RESOURCE" in type_set:
        return "resource"
    if type_set & {"UNIT TOKEN", "EX BASE", "EX RESOURCE"}:
        return "tokenEX"
    return "main"


def extract_pilot_name(raw: dict) -> str | None:
    types = raw.get("types") or []
    if "PILOT" not in types:
        return None
    if types == ["PILOT"]:
        return raw["name"]
    for effect in raw.get("effect") or []:
        if "Pilot" in (effect.get("triggers") or []):
            match = BRACKET_NAME_PATTERN.search(effect.get("description") or "")
            if match:
                return match.group(1).strip()
    return None


def extract_keywords(raw: dict) -> tuple[list[dict], set[str]]:
    found: dict[str, int | None] = {}
    unknown: set[str] = set()
    for effect in raw.get("effect") or []:
        desc = effect.get("description") or ""
        for match in KEYWORD_PATTERN.finditer(desc):
            name = match.group(1).strip()
            value = int(match.group(2)) if match.group(2) is not None else None
            if name not in KNOWN_KEYWORDS:
                unknown.add(name)
                continue
            existing = found.get(name)
            if name not in found or (value is not None and (existing is None or value > existing)):
                found[name] = value
    result = [
        {"name": name, "value": found[name]}
        for name in sorted(found.keys())
    ]
    return result, unknown


def extract_triggers(raw: dict) -> list[str]:
    seen: list[str] = []
    for effect in raw.get("effect") or []:
        for trig in effect.get("triggers") or []:
            cleaned = trig.strip()
            if cleaned and cleaned not in seen:
                seen.append(cleaned)
    return seen


def extract_token_codes(raw: dict, token_by_name: dict[str, list[str]]) -> list[str]:
    codes: list[str] = []
    for effect in raw.get("effect") or []:
        desc = effect.get("description") or ""
        if "token" not in desc.lower():
            continue
        for match in TOKEN_DEPLOY_PATTERN.finditer(desc):
            token_name = normalize_key(match.group(1))
            for code in token_by_name.get(token_name, []):
                if code not in codes:
                    codes.append(code)
    return codes


def extract_referenced_traits(raw: dict, known_traits: set[str]) -> list[str]:
    seen: list[str] = []
    for effect in raw.get("effect") or []:
        desc = effect.get("description") or ""
        for match in PAREN_TRAIT_PATTERN.finditer(desc):
            candidate = match.group(1).strip()
            if candidate in known_traits and candidate not in seen:
                seen.append(candidate)
    return seen


def main() -> int:
    parser = argparse.ArgumentParser(description="Prepare Shufl canonical card catalog and image bundle.")
    parser.add_argument("--input-json", default="transformed_cards.json")
    parser.add_argument("--input-images", default="images")
    parser.add_argument("--output-json", default="shufl/Resources/catalog.json")
    parser.add_argument("--output-bundle", default="shufl/Resources/CardImages.bundle")
    args = parser.parse_args()

    input_json = Path(args.input_json)
    input_images = Path(args.input_images)
    output_json = Path(args.output_json)
    output_bundle = Path(args.output_bundle)

    if not input_json.exists():
        print(f"ERROR: Input JSON not found: {input_json}", file=sys.stderr)
        return 1
    if not input_images.is_dir():
        print(f"ERROR: Input images directory not found: {input_images}", file=sys.stderr)
        return 1

    with input_json.open("r", encoding="utf-8") as f:
        raw_cards: list[dict] = json.load(f)

    # First pass: index UNIT TOKEN cards by normalized name and collect all known traits.
    token_by_name: dict[str, list[str]] = {}
    known_traits: set[str] = set()
    for raw in raw_cards:
        for tr in raw.get("trait") or []:
            if tr and tr.strip():
                known_traits.add(tr.strip())
        if "UNIT TOKEN" in (raw.get("types") or []):
            key = normalize_key(raw["name"])
            token_by_name.setdefault(key, []).append(raw["card_code"])

    # Prepare clean output bundle directory.
    if output_bundle.exists():
        shutil.rmtree(output_bundle)
    output_bundle.mkdir(parents=True, exist_ok=True)
    output_json.parent.mkdir(parents=True, exist_ok=True)

    normalized_cards: list[dict] = []
    unknown_keywords: set[str] = set()
    total_variants = 0
    missing_images: list[str] = []

    for raw in raw_cards:
        code: str = raw["card_code"].strip()
        set_code = code.split("-")[0]
        types: list[str] = raw.get("types") or []
        section = infer_section(types)
        level = int(raw["level"]) if raw.get("level") is not None else 0
        cost = int(raw["cost"]) if raw.get("cost") is not None else 0
        ap = int(raw["ap"]) if raw.get("ap") is not None else 0
        hp = int(raw["hp"]) if raw.get("hp") is not None else 0
        color = raw.get("color") or None
        zone = raw.get("zone") or None
        traits: list[str] = raw.get("trait") or []
        link_raw = raw.get("link") or {}
        link = {
            "pilots": link_raw.get("pilots") or [],
            "traits": link_raw.get("traits") or [],
        }

        effects = [
            {
                "triggers": eff.get("triggers") or [],
                "cost": int(eff["cost"]) if eff.get("cost") is not None else 0,
                "description": (eff.get("description") or "").strip(),
            }
            for eff in (raw.get("effect") or [])
        ]

        triggers = extract_triggers(raw)
        has_burst = "Burst" in triggers
        keywords, unk_kw = extract_keywords(raw)
        unknown_keywords.update(unk_kw)
        pilot_name = extract_pilot_name(raw)
        token_codes = extract_token_codes(raw, token_by_name)
        referenced_traits = extract_referenced_traits(raw, known_traits)

        # Sort raw variants so base rarities (C, U, R, LR) always precede alt-arts (+, ++, P).
        raw_variants = sorted(
            raw.get("variants") or [],
            key=lambda v: rarity_sort_key(v.get("rarity") or ""),
        )

        # Deduplicate visual variants by source image link or filename and emit clean bundle filenames.
        seen_keys: set[str] = set()
        variants: list[dict] = []
        for var in raw_variants:
            src_name = os.path.basename(var.get("local_image_path") or "")
            dedupe_key = (var.get("image_link") or "").strip() or src_name
            if not src_name or dedupe_key in seen_keys or src_name in seen_keys:
                continue
            seen_keys.add(dedupe_key)
            seen_keys.add(src_name)

            src_path = input_images / src_name
            if not src_path.exists():
                missing_images.append(f"{code}: {src_name}")
                continue

            variant_index = len(variants)
            variant_id = f"{code}-{variant_index}"
            dest_filename = f"{variant_id}.webp"
            shutil.copy2(src_path, output_bundle / dest_filename)

            variants.append(
                {
                    "id": variant_id,
                    "rarity": (var.get("rarity") or "").strip(),
                    "imageName": dest_filename,
                }
            )
            total_variants += 1

        if not variants:
            print(f"ERROR: Card {code} has no valid variants.", file=sys.stderr)
            return 1

        normalized_cards.append(
            {
                "code": code,
                "setCode": set_code,
                "name": raw["name"].strip(),
                "section": section,
                "cost": cost,
                "level": level,
                "color": color,
                "types": types,
                "ap": ap,
                "hp": hp,
                "traits": traits,
                "zone": zone,
                "pilotName": pilot_name,
                "link": link,
                "triggers": triggers,
                "hasBurst": has_burst,
                "keywords": keywords,
                "tokenCodes": token_codes,
                "referencedTraits": referenced_traits,
                "effects": effects,
                "variants": variants,
            }
        )

    if missing_images:
        print(f"ERROR: {len(missing_images)} missing images:", file=sys.stderr)
        for item in missing_images[:20]:
            print(f"  - {item}", file=sys.stderr)
        return 1

    normalized_cards.sort(key=lambda c: c["code"])

    document = {
        "schemaVersion": 1,
        "cards": normalized_cards,
    }

    with output_json.open("w", encoding="utf-8") as f:
        json.dump(document, f, ensure_ascii=False, separators=(",", ":"))

    json_kb = output_json.stat().st_size / 1024
    bundle_mb = sum(p.stat().st_size for p in output_bundle.iterdir() if p.is_file()) / (1024 * 1024)
    print(f"Generated {output_json} ({len(normalized_cards)} cards, {json_kb:.1f} KB)")
    print(f"Generated {output_bundle} ({total_variants} images, {bundle_mb:.1f} MB)")
    if unknown_keywords:
        print(f"Note: ignored unknown <...> tags: {sorted(unknown_keywords)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
