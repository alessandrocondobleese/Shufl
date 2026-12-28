"""Canonical Gundam TCG text, rules, series, product & Link (CR 3-2-6-4) normalization."""

from __future__ import annotations

import hashlib
import json
import os
import re
import urllib.parse
from typing import Any

KNOWN_KEYWORDS = {
    "Blocker",
    "High-Maneuver",
    "Breach",
    "First Strike",
    "Repair",
    "Suppression",
    "Support",
}

CANONICAL_CARD_TYPES = {
    "UNIT",
    "PILOT",
    "COMMAND",
    "BASE",
    "RESOURCE",
    "UNIT TOKEN",
    "BASE TOKEN",
    "EX BASE",
    "EX RESOURCE",
}

CIRCLED_COSTS = {
    "①": 1,
    "②": 2,
    "③": 3,
    "④": 4,
    "⑤": 5,
    "⑥": 6,
    "⑦": 7,
    "⑧": 8,
    "⑨": 9,
    "⑩": 10,
}

INVISIBLE_UNICODE_PATTERN = re.compile(r"[\u200b-\u200d\ufeff]")
LEADING_TRIGGER_PREFIX_PATTERN = re.compile(r"^(?:\s*/?\s*【([^】]+)】)+")
SINGLE_TRIGGER_PATTERN = re.compile(r"【([^】]+)】")
LEADING_COST_PATTERN = re.compile(r"^\s*([①②③④⑤⑥⑦⑧⑨⑩])")
KEYWORD_PATTERN = re.compile(r"<([A-Za-z][A-Za-z\- ]+?)(?:\s+(\d+))?>")
LEADING_KEYWORDS_PATTERN = re.compile(r"^(?:\s*<([A-Za-z][A-Za-z\- ]+?)(?:\s+(\d+))?>)+")
SELF_GAIN_KEYWORD_PATTERN = re.compile(
    r"(?:this Unit(?:\s+also)?\s+gains|it\s+gains)\s+<([A-Za-z][A-Za-z\- ]+?)(?:\s+(\d+))?>",
    re.IGNORECASE,
)
BRACKET_NAME_PATTERN = re.compile(r"\[([^\]]+)\]")
PAREN_TRAIT_PATTERN = re.compile(r"\(([^()]+)\)")
DUAL_PILOT_LINE_PATTERN = re.compile(r"【Pilot】\s*\[([^\]]+)\]")
TOKEN_DEPLOY_PATTERN = re.compile(
    r"\[([^\]]+)\]\((?:[^()]|\([^()]*\))*\)\s*(?:Unit|Base)\s*tokens?",
    re.IGNORECASE,
)
ENEMY_PREFIX_PATTERN = re.compile(r"\b(?:enemy|opponent(?:'s)?)\b[^.;]*$", re.IGNORECASE)
URL_ALT_SUFFIX_PATTERN = re.compile(
    r"_(?:p|r|sp|alt|c|e)(\d+)(?:_|\.[a-z0-9]+|$)", re.IGNORECASE
)

# Canonical Gundam series aliases & multi-series splitter (empirically verified on Bandai's data)
SERIES_ALIAS_MAP: dict[str, str] = {
    "mobile suit gundam iron-blooded orphans": "Mobile Suit Gundam: Iron-Blooded Orphans",
    "mobile suit gundam: iron-blooded orphans": "Mobile Suit Gundam: Iron-Blooded Orphans",
    'mobile suit gundam: hathaway"s flash': "Mobile Suit Gundam: Hathaway's Flash",
    "mobile suit gundam: hathaway's flash": "Mobile Suit Gundam: Hathaway's Flash",
    "mobile suit gundam char's counterattack": "Mobile Suit Gundam: Char's Counterattack",
    "mobile suit gundam: char's counterattack": "Mobile Suit Gundam: Char's Counterattack",
    "mobile suit gundam uc": "Mobile Suit Gundam Unicorn",
    "mobile suit gundam unicorn": "Mobile Suit Gundam Unicorn",
    "new mobile report gundam wing": "Mobile Suit Gundam Wing",
    "mobile suit gundam wing": "Mobile Suit Gundam Wing",
    "new mobile report gundam wing: endless waltz": "Mobile Suit Gundam Wing: Endless Waltz",
    "mobile suit gundam wing: endless waltz": "Mobile Suit Gundam Wing: Endless Waltz",
    "mobile suit gundam": "Mobile Suit Gundam",
    "mobile suit gundam 00": "Mobile Suit Gundam 00",
    "mobile suit gundam 0080: war in the pocket": "Mobile Suit Gundam 0080: War in the Pocket",
    "mobile suit gundam 0083": "Mobile Suit Gundam 0083",
    "mobile suit gundam age": "Mobile Suit Gundam AGE",
    "mobile suit gundam gquuuuuux": "Mobile Suit Gundam GQuuuuuuX",
    "mobile suit gundam seed": "Mobile Suit Gundam SEED",
    "mobile suit gundam seed destiny": "Mobile Suit Gundam SEED DESTINY",
    "mobile suit gundam the witch from mercury": "Mobile Suit Gundam the Witch from Mercury",
    "mobile suit gundam zz": "Mobile Suit Gundam ZZ",
    "mobile suit v gundam": "Mobile Suit V Gundam",
    "mobile suit z gundam": "Mobile Suit Z Gundam",
    "mobile fighter g gundam": "Mobile Fighter G Gundam",
    "after war gundam x": "After War Gundam X",
    "sd gundam g generation eternal": "SD Gundam G Generation ETERNAL",
    "∀ gundam": "∀ Gundam",
    "gundam rogue orbit": "GUNDAM ROGUE ORBIT",
}

# Longest-first regex to cleanly split concatenated multi-series titles from Bandai
_KNOWN_SERIES_SPLIT_PATTERN = re.compile(
    "|".join(re.escape(k) for k in sorted(SERIES_ALIAS_MAP.keys(), key=len, reverse=True)),
    re.IGNORECASE,
)


def clean_text(text: str | None) -> str:
    if not text:
        return ""
    cleaned = INVISIBLE_UNICODE_PATTERN.sub("", str(text))
    cleaned = cleaned.replace("\u00a0", " ")
    cleaned = re.sub(r"[ \t]+", " ", cleaned)
    return cleaned.strip()


def clean_optional_field(text: str | None) -> str | None:
    cleaned = clean_text(text)
    if not cleaned or cleaned == "-":
        return None
    return cleaned


def parse_int(value: Any, default: int = 0) -> int:
    if value is None or isinstance(value, bool):
        return default
    if isinstance(value, int):
        return value
    cleaned = clean_text(str(value))
    if not cleaned or cleaned == "-":
        return default
    if cleaned.startswith("+") and cleaned[1:].isdigit():
        return int(cleaned[1:])
    if cleaned.isdigit():
        return int(cleaned)
    match = re.search(r"-?\d+", cleaned)
    return int(match.group(0)) if match else default


def normalize_key(text: str) -> str:
    return re.sub(r"\s+", " ", clean_text(text)).casefold()


def clean_effect_description(text: str, cost: int) -> str:
    cleaned = clean_text(text)
    if cost > 0:
        cleaned = re.sub(r"^[：:]\s*", "", cleaned)
    else:
        cleaned = re.sub(r"^：\s*", "", cleaned)
    return cleaned


def parse_types(raw_type: str | None, raw_description: str | None) -> list[str]:
    types: list[str] = []
    desc = clean_text(raw_description)
    if desc and DUAL_PILOT_LINE_PATTERN.search(desc):
        types.append("PILOT")

    base_type = clean_text(raw_type).replace("・", " ").replace("･", " ").upper()
    base_type = re.sub(r"\s+", " ", base_type).strip()
    if base_type and base_type not in types:
        types.append(base_type)
    return types


def parse_traits(raw_trait: str | list[str] | None) -> list[str]:
    if not raw_trait:
        return []
    if isinstance(raw_trait, list):
        return [clean_text(t) for t in raw_trait if clean_text(t)]
    cleaned = clean_text(raw_trait)
    if not cleaned or cleaned == "-":
        return []
    found = [clean_text(m) for m in PAREN_TRAIT_PATTERN.findall(cleaned)]
    return [t for t in found if t]


def parse_zones(raw_zone: str | None) -> list[str]:
    cleaned = clean_optional_field(raw_zone)
    if not cleaned:
        return []
    zones: list[str] = []
    for candidate in ("Space", "Earth"):
        if re.search(rf"\b{candidate}\b", cleaned, re.IGNORECASE):
            zones.append(candidate)
    return zones


def parse_series(raw_source_title: str | None) -> list[str]:
    """
    Canonicalize Bandai's `Source Title` into 0..N clean `:Series` names.
    Fixes known typos (e.g. `Hathaway"s Flash`, `IRON-BLOODED ORPHANS`, `UC`)
    and splits multi-series crossover cards cleanly.
    """
    cleaned = clean_optional_field(raw_source_title)
    if not cleaned:
        return []

    lowered = cleaned.casefold()
    if lowered in SERIES_ALIAS_MAP:
        return [SERIES_ALIAS_MAP[lowered]]

    # Check if the string is a concatenation of known series titles
    matches = list(_KNOWN_SERIES_SPLIT_PATTERN.finditer(cleaned))
    if matches:
        covered = "".join(m.group(0) for m in matches)
        remainder = _KNOWN_SERIES_SPLIT_PATTERN.sub("", cleaned).strip(" /·,-")
        if not remainder and covered:
            out: list[str] = []
            for m in matches:
                canonical = SERIES_ALIAS_MAP[m.group(0).casefold()]
                if canonical not in out:
                    out.append(canonical)
            return out

    # Preserve unknown future Gundam series gracefully (fixing stray double quotes)
    return [cleaned.replace('"', "'")]


def parse_products(entry: dict[str, Any]) -> tuple[str | None, list[str]]:
    """Return `(primary_label, unique_product_list)` from `where_to_get` + `categories`."""
    where = clean_optional_field(entry.get("where_to_get"))
    cats = [clean_text(c) for c in (entry.get("categories") or []) if clean_optional_field(c)]

    products: list[str] = []
    if where:
        products.append(where)
    for cat in cats:
        if cat not in products:
            products.append(cat)

    primary_label = where or (cats[0] if cats else None)
    return primary_label, products


def parse_link(
    raw_link: str | dict[str, Any] | None, known_traits: set[str] | None = None
) -> dict[str, list[str]]:
    """
    Parse Gundam TCG Link conditions cleanly.
    Strips `[Pilot Name]` brackets BEFORE scanning `(Trait)` so pilot subtitles
    like `[Amate Yuzuriha (Machu)]` never become bogus link traits.
    """
    if not raw_link:
        return {"pilots": [], "traits": []}

    if isinstance(raw_link, dict):
        pilots = [clean_text(p) for p in (raw_link.get("pilots") or []) if clean_text(p)]
        raw_traits = [clean_text(t) for t in (raw_link.get("traits") or []) if clean_text(t)]
    else:
        text = clean_text(raw_link)
        if not text or text == "-":
            return {"pilots": [], "traits": []}
        pilots = [clean_text(p) for p in BRACKET_NAME_PATTERN.findall(text) if clean_text(p)]
        without_pilots = BRACKET_NAME_PATTERN.sub(" ", text)
        raw_traits = [clean_text(t) for t in PAREN_TRAIT_PATTERN.findall(without_pilots) if clean_text(t)]

    if known_traits is not None:
        traits = [t for t in raw_traits if t in known_traits]
    else:
        traits = raw_traits

    return {
        "pilots": list(dict.fromkeys(pilots)),
        "traits": list(dict.fromkeys(traits)),
    }


def contains_word_boundary_phrase(text: str, phrase: str) -> bool:
    """
    Official Gundam TCG CR 3-2-6-4 word-boundary phrase matcher.
    Matches `[Elan Ceres]` against `Elan Ceres (Enhanced Person Number 4)`,
    while `[Allelujah Haptism]` does NOT match `Hallelujah Haptism`.
    """
    norm_text = clean_text(text).casefold()
    norm_phrase = clean_text(phrase).casefold()
    if not norm_phrase:
        return False
    if norm_text == norm_phrase:
        return True

    start = 0
    while True:
        idx = norm_text.find(norm_phrase, start)
        if idx == -1:
            return False
        end = idx + len(norm_phrase)
        left_ok = idx == 0 or not norm_text[idx - 1].isalnum()
        right_ok = end == len(norm_text) or not norm_text[end].isalnum()
        if left_ok and right_ok:
            return True
        start = end


def match_link_cr_3_2_6_4(
    unit_link_pilots: list[str],
    unit_link_traits: list[str],
    pilot_name: str | None,
    pilot_traits: list[str],
) -> tuple[str, str] | None:
    """
    Evaluate Gundam TCG CR 3-2-6-4 Link compatibility between a Unit and a Pilot card.
    Returns `("pilot_name", matched_pilot)` or `("trait", matched_trait)` or `None`.
    """
    if not unit_link_pilots and not unit_link_traits:
        return None
    if pilot_name:
        for req_pilot in unit_link_pilots:
            if contains_word_boundary_phrase(pilot_name, req_pilot):
                return ("pilot_name", req_pilot)
    if unit_link_traits and pilot_traits:
        pilot_trait_set = {normalize_key(t) for t in pilot_traits}
        for req_trait in unit_link_traits:
            if normalize_key(req_trait) in pilot_trait_set:
                return ("trait", req_trait)
    return None


def parse_effects_from_description(description_text: str | None) -> list[dict[str, Any]]:
    if not description_text:
        return []

    raw_text = INVISIBLE_UNICODE_PATTERN.sub("", description_text).replace("\u00a0", " ")
    if raw_text.strip() in ("", "-"):
        return []

    effects: list[dict[str, Any]] = []
    for raw_line in raw_text.splitlines():
        line = clean_text(raw_line)
        if not line or line == "-":
            continue

        triggers: list[str] = []
        remainder = line

        prefix_match = LEADING_TRIGGER_PREFIX_PATTERN.match(remainder)
        if prefix_match:
            prefix_text = prefix_match.group(0)
            for trig in SINGLE_TRIGGER_PATTERN.findall(prefix_text):
                cleaned_trig = clean_text(trig.replace("･", " ").replace("・", " "))
                if cleaned_trig:
                    triggers.append(cleaned_trig)
            remainder = remainder[prefix_match.end() :].lstrip()

        cost = 0
        cost_match = LEADING_COST_PATTERN.match(remainder)
        if cost_match:
            cost = CIRCLED_COSTS.get(cost_match.group(1), 0)
            remainder = remainder[cost_match.end() :].lstrip()

        desc = clean_effect_description(remainder, cost)
        effects.append({"triggers": triggers, "cost": cost, "description": desc})
    return effects


def infer_section(code: str, types: list[str]) -> str:
    type_set = set(types)
    if "RESOURCE" in type_set:
        return "resource"
    if code.startswith("T-") or (type_set & {"UNIT TOKEN", "BASE TOKEN", "EX BASE", "EX RESOURCE"}):
        return "tokenEX"
    return "main"


def extract_pilot_name(name: str, types: list[str], effects: list[dict[str, Any]]) -> str | None:
    if "PILOT" not in types:
        return None
    if types == ["PILOT"]:
        return clean_text(name) or None
    for effect in effects:
        if "Pilot" in (effect.get("triggers") or []):
            match = BRACKET_NAME_PATTERN.search(effect.get("description") or "")
            if match:
                return clean_text(match.group(1)) or None
    return None


def extract_keywords(
    types: list[str], effects: list[dict[str, Any]]
) -> tuple[list[dict[str, Any]], set[str]]:
    found: dict[str, int | None] = {}
    unknown: set[str] = set()
    if not (set(types) & {"UNIT", "UNIT TOKEN"}):
        return [], unknown

    def record(kw_name: str, val_str: str | None) -> None:
        kw_name = clean_text(kw_name)
        value = int(val_str) if val_str is not None else None
        if kw_name not in KNOWN_KEYWORDS:
            unknown.add(kw_name)
            return
        existing = found.get(kw_name)
        if kw_name not in found or (value is not None and (existing is None or value > existing)):
            found[kw_name] = value

    for effect in effects:
        desc = effect.get("description") or ""
        lead = LEADING_KEYWORDS_PATTERN.match(desc)
        if lead:
            for match in KEYWORD_PATTERN.finditer(lead.group(0)):
                record(match.group(1), match.group(2))
        if not re.search(r"Choose\s+\d+\s+(?:of your|friendly|other)", desc, re.IGNORECASE):
            for match in SELF_GAIN_KEYWORD_PATTERN.finditer(desc):
                record(match.group(1), match.group(2))

    return [{"name": k, "value": found[k]} for k in sorted(found.keys())], unknown


def extract_triggers(effects: list[dict[str, Any]]) -> list[str]:
    seen: list[str] = []
    for effect in effects:
        for trig in effect.get("triggers") or []:
            cleaned = clean_text(trig)
            if cleaned and cleaned not in seen:
                seen.append(cleaned)
    return seen


def extract_token_codes(
    effects: list[dict[str, Any]], token_by_name: dict[str, list[str]]
) -> list[str]:
    codes: list[str] = []
    for effect in effects:
        desc = effect.get("description") or ""
        if "token" not in desc.lower():
            continue
        for match in TOKEN_DEPLOY_PATTERN.finditer(desc):
            token_name = normalize_key(match.group(1))
            for code in token_by_name.get(token_name, []):
                if code not in codes:
                    codes.append(code)
    return codes


def extract_referenced_traits(effects: list[dict[str, Any]], known_traits: set[str]) -> list[str]:
    seen: list[str] = []
    for effect in effects:
        for trig in effect.get("triggers") or []:
            for match in PAREN_TRAIT_PATTERN.finditer(trig):
                candidate = clean_text(match.group(1))
                if candidate in known_traits and candidate not in seen:
                    seen.append(candidate)

        desc = TOKEN_DEPLOY_PATTERN.sub("", effect.get("description") or "")
        for match in PAREN_TRAIT_PATTERN.finditer(desc):
            candidate = clean_text(match.group(1))
            if candidate not in known_traits:
                continue
            prefix = desc[max(0, match.start() - 55) : match.start()]
            if ENEMY_PREFIX_PATTERN.search(prefix):
                continue
            if candidate not in seen:
                seen.append(candidate)
    return seen


def rarity_sort_key(
    rarity: str, image_link: str = "", source_url: str = ""
) -> tuple[int, int, int, int, str, str]:
    cleaned = clean_text(rarity).upper()
    if cleaned == "-":
        cleaned = ""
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

    url_path = urllib.parse.urlparse(image_link).path
    url_basename = os.path.basename(url_path)
    alt_match = URL_ALT_SUFFIX_PATTERN.search(url_basename)
    has_alt_suffix = 1 if alt_match else 0
    alt_num = int(alt_match.group(1)) if alt_match else 0

    return (tier, plus_count, has_alt_suffix, alt_num, cleaned, image_link or source_url)


def is_alt_art_rarity(rarity: str, variant_index: int) -> bool:
    if variant_index > 0:
        return True
    cleaned = clean_text(rarity).upper()
    return "+" in cleaned or cleaned.startswith(("P", "LK"))


def canonical_image_url(image_link: str) -> str:
    """Strip cache-buster query string (`?261016`) for stable hashing & deduplication."""
    parsed = urllib.parse.urlsplit(image_link)
    return urllib.parse.urlunsplit((parsed.scheme, parsed.netloc, parsed.path, "", ""))


def stable_image_cache_filename(card_code: str, image_link: str) -> str:
    """Collision-free filename from card code + URL slug + short SHA-1."""
    canon = canonical_image_url(image_link)
    parsed = urllib.parse.urlparse(canon)
    base = os.path.basename(parsed.path)
    stem, ext = os.path.splitext(base)
    ext = ext.lstrip(".").lower()
    if not ext or len(ext) > 5 or not ext.isalnum():
        ext = "webp"
    safe_code = re.sub(r"[^A-Za-z0-9_-]", "_", card_code)
    safe_stem = re.sub(r"[^A-Za-z0-9_-]", "_", stem)[:48] or "art"
    url_hash = hashlib.sha1(canon.encode("utf-8")).hexdigest()[:8]
    return f"{safe_code}__{safe_stem}__{url_hash}.{ext}"


def compute_card_content_hash(card_payload: dict[str, Any]) -> str:
    """Deterministic SHA-256 fingerprint for delta detection in Neo4j/LLM/Embeddings."""
    filtered = {k: v for k, v in card_payload.items() if k != "content_hash"}
    encoded = json.dumps(filtered, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode(
        "utf-8"
    )
    return hashlib.sha256(encoded).hexdigest()
