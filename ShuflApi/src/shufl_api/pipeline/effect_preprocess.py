"""Deterministic trigger parsing, effect preprocessing & conditional Pair-effect matching."""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass, field

from shufl_api.catalog.models import CardEffect, EnrichedCard
from shufl_api.catalog.normalizer import PAREN_TRAIT_PATTERN, clean_text, normalize_key

DEVELOPMENT_PATTERN = re.compile(
    r"^(Deploy|When Paired|When Linked)\s+Development\s+(\d+)$", re.IGNORECASE
)
PAIR_CONDITIONAL_PATTERN = re.compile(r"^(When Paired|During Pair)\s+(.+?)\s+Pilot$", re.IGNORECASE)
LEVEL_HIGHER_PATTERN = re.compile(r"Lv\.?\s*(\d+)\s+or\s+Higher", re.IGNORECASE)
LEVEL_LOWER_PATTERN = re.compile(r"Lv\.?\s*(\d+)\s+or\s+Lower", re.IGNORECASE)
COLOR_NAMES = ("Blue", "Green", "White", "Red", "Purple")
MULTIPLAYER_PATTERN = re.compile(
    r"\b(?:2 or more enemy players|each enemy player|all enemy players|another player)\b",
    re.IGNORECASE,
)
DUAL_PILOT_IDENTITY_ONLY = re.compile(r"^\[[^\]]+\]$")


@dataclass(frozen=True)
class ParsedTrigger:
    raw: str
    base_name: str
    development_cost: int | None = None
    required_pilot_color: str | None = None
    required_pilot_traits: tuple[str, ...] = ()
    required_pilot_min_lv: int | None = None
    required_pilot_max_lv: int | None = None

    @property
    def is_conditional_pair_trigger(self) -> bool:
        return self.base_name in ("When Paired", "During Pair") and any(
            [
                self.required_pilot_color is not None,
                bool(self.required_pilot_traits),
                self.required_pilot_min_lv is not None,
                self.required_pilot_max_lv is not None,
            ]
        )

    def to_rel_props(self) -> dict[str, object]:
        return {
            "rawTrigger": self.raw,
            "developmentCost": self.development_cost,
            "requiredPilotColor": self.required_pilot_color,
            "requiredPilotTraits": list(self.required_pilot_traits),
            "requiredPilotMinLv": self.required_pilot_min_lv,
            "requiredPilotMaxLv": self.required_pilot_max_lv,
        }


@dataclass
class PreprocessedEffect:
    id: str
    card_code: str
    index: int
    raw_description: str
    activation_cost: int
    once_per_turn: bool
    is_burst_effect: bool
    is_multiplayer_scaling: bool
    triggers: list[ParsedTrigger] = field(default_factory=list)
    effect_hash: str = ""


def parse_trigger(raw_trigger: str) -> ParsedTrigger:
    """Normalize any of Bandai's 41+ trigger strings into a base `:Trigger` + qualifiers."""
    cleaned = clean_text(raw_trigger)

    dev_match = DEVELOPMENT_PATTERN.match(cleaned)
    if dev_match:
        base_raw = dev_match.group(1)
        base_map = {
            "deploy": "Deploy",
            "when paired": "When Paired",
            "when linked": "When Linked",
        }
        return ParsedTrigger(
            raw=cleaned,
            base_name=base_map[base_raw.casefold()],
            development_cost=int(dev_match.group(2)),
        )

    pair_match = PAIR_CONDITIONAL_PATTERN.match(cleaned)
    if pair_match:
        base_name = "When Paired" if pair_match.group(1).casefold() == "when paired" else "During Pair"
        qualifier = clean_text(pair_match.group(2))

        req_traits = tuple(clean_text(t) for t in PAREN_TRAIT_PATTERN.findall(qualifier) if clean_text(t))

        req_color: str | None = None
        for col in COLOR_NAMES:
            if re.search(rf"\b{col}\b", qualifier, re.IGNORECASE):
                req_color = col
                break

        min_lv: int | None = None
        max_lv: int | None = None
        hi_match = LEVEL_HIGHER_PATTERN.search(qualifier)
        if hi_match:
            min_lv = int(hi_match.group(1))
        lo_match = LEVEL_LOWER_PATTERN.search(qualifier)
        if lo_match:
            max_lv = int(lo_match.group(1))

        return ParsedTrigger(
            raw=cleaned,
            base_name=base_name,
            required_pilot_color=req_color,
            required_pilot_traits=req_traits,
            required_pilot_min_lv=min_lv,
            required_pilot_max_lv=max_lv,
        )

    return ParsedTrigger(raw=cleaned, base_name=cleaned)


def is_pure_reminder_line(effect: CardEffect) -> bool:
    """True for standalone parenthetical reminder lines with no triggers or activation cost."""
    if effect.triggers or effect.cost > 0:
        return False
    desc = clean_text(effect.description)
    return desc.startswith("(") and desc.endswith(")")


def is_dual_pilot_name_line(effect: CardEffect) -> bool:
    """True for the `【Pilot】[Lowe Guele]` identity marker on dual Pilot+Command cards."""
    if effect.triggers != ["Pilot"]:
        return False
    return bool(DUAL_PILOT_IDENTITY_ONLY.match(clean_text(effect.description)))


def compute_effect_hash(triggers: list[str], cost: int, description: str) -> str:
    payload = json.dumps(
        {"triggers": triggers, "cost": cost, "description": description},
        sort_keys=True,
        ensure_ascii=False,
        separators=(",", ":"),
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def preprocess_card_effects(card: EnrichedCard) -> list[PreprocessedEffect]:
    """
    Clean raw `CardEffect` lines into semantic `:Effect` clauses ready for Neo4j & LLM distillation:
    - Merges `■...` continuation lines into their parent effect (e.g. `Deploy Development N`).
    - Drops pure parenthetical reminder texts and dual-pilot identity markers (`【Pilot】[Name]`).
    - Normalizes triggers and computes stable `effectHash`.
    """
    merged: list[tuple[list[str], int, str]] = []
    for eff in card.effects:
        desc = clean_text(eff.description)
        if not desc or desc == "-":
            continue
        if is_pure_reminder_line(eff) or is_dual_pilot_name_line(eff):
            continue

        if desc.startswith("■") and not eff.triggers and merged:
            prev_trigs, prev_cost, prev_desc = merged[-1]
            merged[-1] = (prev_trigs, prev_cost, f"{prev_desc}\n{desc}")
            continue

        merged.append((list(eff.triggers), eff.cost, desc))

    out: list[PreprocessedEffect] = []
    for idx, (raw_trigs, cost, desc) in enumerate(merged):
        parsed_trigs = [parse_trigger(t) for t in raw_trigs]
        once_per_turn = any(t.base_name == "Once per Turn" for t in parsed_trigs)
        is_burst = any(t.base_name == "Burst" for t in parsed_trigs)
        # Keep non-frequency triggers on ACTIVATES_ON; if empty, assign Continuous
        activation_trigs = [t for t in parsed_trigs if t.base_name != "Once per Turn"]
        if not activation_trigs:
            activation_trigs = [ParsedTrigger(raw="Continuous", base_name="Continuous")]

        out.append(
            PreprocessedEffect(
                id=f"{card.code}#e{idx}",
                card_code=card.code,
                index=idx,
                raw_description=desc,
                activation_cost=cost,
                once_per_turn=once_per_turn,
                is_burst_effect=is_burst,
                is_multiplayer_scaling=bool(MULTIPLAYER_PATTERN.search(desc)),
                triggers=activation_trigs,
                effect_hash=compute_effect_hash(raw_trigs, cost, desc),
            )
        )
    return out


def match_conditional_pair_trigger(trigger: ParsedTrigger, pilot_card: EnrichedCard) -> str | None:
    """
    Check if a Pilot card satisfies a Unit's conditional Pair trigger
    (e.g. `When Paired Purple Pilot`, `During Pair (Vulture) Pilot`, `Lv.4 or Higher Pilot`).
    Returns a human-readable match reason or `None`.
    """
    if not trigger.is_conditional_pair_trigger or "PILOT" not in pilot_card.types:
        return None

    reasons: list[str] = []
    if trigger.required_pilot_color is not None:
        if (pilot_card.color or "").casefold() != trigger.required_pilot_color.casefold():
            return None
        reasons.append(f"color={trigger.required_pilot_color}")

    if trigger.required_pilot_traits:
        pilot_traits = {normalize_key(t) for t in pilot_card.traits}
        matched_traits = [
            t for t in trigger.required_pilot_traits if normalize_key(t) in pilot_traits
        ]
        if not matched_traits:
            return None
        reasons.append(f"trait={matched_traits[0]}")

    if trigger.required_pilot_min_lv is not None:
        if pilot_card.level < trigger.required_pilot_min_lv:
            return None
        reasons.append(f"lv>={trigger.required_pilot_min_lv}")

    if trigger.required_pilot_max_lv is not None:
        if pilot_card.level > trigger.required_pilot_max_lv:
            return None
        reasons.append(f"lv<={trigger.required_pilot_max_lv}")

    return f"{trigger.base_name}: " + ", ".join(reasons)
