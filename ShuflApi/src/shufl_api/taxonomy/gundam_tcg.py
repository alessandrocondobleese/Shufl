"""
Closed Gundam TCG semantic taxonomy (v1) derived empirically from all 1,300 cards / 1,839 effects.

Used to strictly validate LLM effect distillation via Pydantic v2 so downstream Cypher queries
derive `SYNERGIZES_WITH` and `COUNTERS` edges deterministically with zero hallucinated labels.
"""

from __future__ import annotations

from enum import StrEnum
from typing import Literal

from pydantic import BaseModel, Field


class KeywordName(StrEnum):
    BLOCKER = "Blocker"
    BREACH = "Breach"
    REPAIR = "Repair"
    SUPPRESSION = "Suppression"
    HIGH_MANEUVER = "High-Maneuver"
    SUPPORT = "Support"
    FIRST_STRIKE = "First Strike"


class MechanicCode(StrEnum):
    # Combat & Damage
    DEAL_EFFECT_DAMAGE = "DEAL_EFFECT_DAMAGE"
    DESTROY_UNIT = "DESTROY_UNIT"
    BUFF_AP = "BUFF_AP"
    DEBUFF_AP = "DEBUFF_AP"
    BUFF_HP = "BUFF_HP"
    ATTACK_ACTIVE_UNIT = "ATTACK_ACTIVE_UNIT"
    DAMAGE_IMMUNITY = "DAMAGE_IMMUNITY"
    RECOVER_HP = "RECOVER_HP"

    # Board Control & Tempo
    REST_UNIT = "REST_UNIT"
    SET_ACTIVE = "SET_ACTIVE"
    FREEZE_RESTED = "FREEZE_RESTED"
    BOUNCE_TO_HAND = "BOUNCE_TO_HAND"
    BOTTOM_DECK = "BOTTOM_DECK"
    DEPLOY_TOKEN = "DEPLOY_TOKEN"

    # Card Advantage & Deck Manipulation
    DRAW_CARD = "DRAW_CARD"
    DISCARD_HAND = "DISCARD_HAND"
    SEARCH_TOP_DECK = "SEARCH_TOP_DECK"
    TOP_DECK_MANIPULATION = "TOP_DECK_MANIPULATION"

    # Trash / Graveyard
    MILL_TO_TRASH = "MILL_TO_TRASH"
    EXILE_FROM_TRASH = "EXILE_FROM_TRASH"
    RECUR_FROM_TRASH = "RECUR_FROM_TRASH"

    # Resources, Cost & Shields
    RAMP_RESOURCE = "RAMP_RESOURCE"
    RAMP_EX_RESOURCE = "RAMP_EX_RESOURCE"
    SHIELD_ADD_TO_HAND = "SHIELD_ADD_TO_HAND"
    SHIELD_DAMAGE = "SHIELD_DAMAGE"
    SHIELD_PROTECTION = "SHIELD_PROTECTION"
    REDUCE_COST_OR_LEVEL = "REDUCE_COST_OR_LEVEL"

    # Keywords & Restrictions
    GRANT_KEYWORD = "GRANT_KEYWORD"
    DENY_BLOCKER = "DENY_BLOCKER"
    LINK_OR_PAIR_PAYOFF = "LINK_OR_PAIR_PAYOFF"


class GameStateCode(StrEnum):
    ENEMY_RESTED = "ENEMY_RESTED"
    MULTIPLE_RESTED_BOARD = "MULTIPLE_RESTED_BOARD"
    ENEMY_DAMAGED = "ENEMY_DAMAGED"
    SELF_HEALED = "SELF_HEALED"
    TRASH_POPULATED = "TRASH_POPULATED"
    HIGH_RESOURCE_EX = "HIGH_RESOURCE_EX"
    HIGH_RESOURCE_RAMP = "HIGH_RESOURCE_RAMP"
    UNIT_PAIRED = "UNIT_PAIRED"
    UNIT_LINKED = "UNIT_LINKED"
    FRIENDLY_BLOCKER_IN_PLAY = "FRIENDLY_BLOCKER_IN_PLAY"
    WIDE_BOARD_TOKENS = "WIDE_BOARD_TOKENS"
    BASE_IN_PLAY = "BASE_IN_PLAY"
    LOW_SHIELD_OR_SHIELD_TRIGGER = "LOW_SHIELD_OR_SHIELD_TRIGGER"
    HAND_ADVANTAGE = "HAND_ADVANTAGE"
    MULTIPLAYER_POD = "MULTIPLAYER_POD"
    LV3_LOW_CURVE_SWARM = "LV3_LOW_CURVE_SWARM"


MECHANIC_DEFINITIONS: dict[MechanicCode, tuple[str, str]] = {
    MechanicCode.DEAL_EFFECT_DAMAGE: ("combat", "Deals non-battle effect damage to Units or Bases."),
    MechanicCode.DESTROY_UNIT: ("combat", "Directly destroys a Unit (or self-sacrifices a Unit)."),
    MechanicCode.BUFF_AP: ("combat", "Increases AP of a Unit."),
    MechanicCode.DEBUFF_AP: ("combat", "Decreases AP of an enemy Unit."),
    MechanicCode.BUFF_HP: ("combat", "Increases HP of a Unit or Base."),
    MechanicCode.ATTACK_ACTIVE_UNIT: ("combat", "Allows attacking an active (upright) enemy Unit."),
    MechanicCode.DAMAGE_IMMUNITY: ("combat", "Prevents battle or effect damage to a Unit."),
    MechanicCode.RECOVER_HP: ("combat", "Heals / recovers HP on a Unit or Base (incl. Repair)."),
    MechanicCode.REST_UNIT: ("control", "Rests (taps) one or more Units."),
    MechanicCode.SET_ACTIVE: ("control", "Sets a rested Unit back to active (re-stands it)."),
    MechanicCode.FREEZE_RESTED: ("control", "Prevents a rested Unit from becoming active next turn."),
    MechanicCode.BOUNCE_TO_HAND: ("control", "Returns a Unit or card from board to owner's hand."),
    MechanicCode.BOTTOM_DECK: ("control", "Places a card on the bottom of a deck."),
    MechanicCode.DEPLOY_TOKEN: ("control", "Deploys one or more Unit/Base tokens onto the board."),
    MechanicCode.DRAW_CARD: ("advantage", "Draws cards from the deck to hand."),
    MechanicCode.DISCARD_HAND: ("advantage", "Discards cards from hand (as cost or disruption)."),
    MechanicCode.SEARCH_TOP_DECK: ("advantage", "Looks at top N cards and adds matching card(s) to hand."),
    MechanicCode.TOP_DECK_MANIPULATION: ("advantage", "Reorders or peeks at top of deck without pure draw."),
    MechanicCode.MILL_TO_TRASH: ("trash", "Sends cards from deck to trash."),
    MechanicCode.EXILE_FROM_TRASH: ("trash", "Exiles cards from trash from the game (incl. Development)."),
    MechanicCode.RECUR_FROM_TRASH: ("trash", "Returns or deploys cards from trash to hand/board."),
    MechanicCode.RAMP_RESOURCE: ("resources", "Places a permanent Resource into the resource area."),
    MechanicCode.RAMP_EX_RESOURCE: ("resources", "Places one or more one-shot EX Resources."),
    MechanicCode.SHIELD_ADD_TO_HAND: ("resources", "Adds a Shield card to hand (e.g. Base deploy / Burst)."),
    MechanicCode.SHIELD_DAMAGE: ("resources", "Deals damage directly to Shields (incl. Breach/Suppression)."),
    MechanicCode.SHIELD_PROTECTION: ("resources", "Prevents damage to Shields or adds Shields."),
    MechanicCode.REDUCE_COST_OR_LEVEL: ("resources", "Reduces cost or level requirement to play a card."),
    MechanicCode.GRANT_KEYWORD: ("keywords", "Grants an official combat keyword (<Blocker>, <Breach>, etc.)."),
    MechanicCode.DENY_BLOCKER: ("keywords", "Prevents enemy Units from activating <Blocker> or bypasses it."),
    MechanicCode.LINK_OR_PAIR_PAYOFF: ("keywords", "Rewards pairing or linking Units with Pilots."),
}

GAMESTATE_DEFINITIONS: dict[GameStateCode, str] = {
    GameStateCode.ENEMY_RESTED: "One or more enemy Units are rested on board.",
    GameStateCode.MULTIPLE_RESTED_BOARD: "Multiple (2+ / 3+) rested Units exist in play.",
    GameStateCode.ENEMY_DAMAGED: "An enemy Unit has damage counters (damaged state).",
    GameStateCode.SELF_HEALED: "A friendly Unit recovers HP (via Repair or heal effect).",
    GameStateCode.TRASH_POPULATED: "Cards exist in trash as fuel for Development/exile/recursion.",
    GameStateCode.HIGH_RESOURCE_EX: "Player or opponent holds EX Resource(s).",
    GameStateCode.HIGH_RESOURCE_RAMP: "Accelerated permanent Resources ahead of curve.",
    GameStateCode.UNIT_PAIRED: "A Unit is paired with a Pilot.",
    GameStateCode.UNIT_LINKED: "A Unit is linked with a matching Link Pilot.",
    GameStateCode.FRIENDLY_BLOCKER_IN_PLAY: "A friendly Unit with <Blocker> is in play.",
    GameStateCode.WIDE_BOARD_TOKENS: "Multiple Units / Tokens occupy the friendly board.",
    GameStateCode.BASE_IN_PLAY: "A Base is deployed in the shield area.",
    GameStateCode.LOW_SHIELD_OR_SHIELD_TRIGGER: "Shield area manipulation, Burst, or low Shield count.",
    GameStateCode.HAND_ADVANTAGE: "Large hand size or card advantage.",
    GameStateCode.MULTIPLAYER_POD: "Multiplayer game with 2+ enemy players.",
    GameStateCode.LV3_LOW_CURVE_SWARM: "Deploying or maintaining Lv.3 or lower Units.",
}


class MechanicApplication(BaseModel):
    mechanic: MechanicCode
    target_owner: Literal["self", "friendly", "enemy", "all", "none"] = "none"
    target_type: Literal[
        "Unit", "Pilot", "Command", "Base", "Shield", "Resource", "Card", "Player", "Token", "None"
    ] = "None"
    target_max_lv: int | None = None
    target_min_lv: int | None = None
    target_max_hp: int | None = None
    magnitude: int | None = None
    duration: Literal["instant", "this_battle", "this_turn", "next_turn", "permanent"] = "instant"
    is_cost: bool = False
    is_optional: bool = False


class StateLink(BaseModel):
    state: GameStateCode
    strength: int = Field(default=2, ge=1, le=3)


class StateRequirement(BaseModel):
    state: GameStateCode
    is_hard_condition: bool = True


class KeywordGrant(BaseModel):
    keyword: KeywordName
    value: int | None = None
    target_owner: Literal["self", "friendly"] = "self"
    duration: Literal["this_battle", "this_turn", "permanent"] = "this_turn"


class KeywordCounter(BaseModel):
    keyword: KeywordName
    mechanism: Literal["damage", "bounce", "bypass", "disable", "destroy"]


class DistilledEffectSchema(BaseModel):
    """Strict output contract for LLM semantic distillation of a single Gundam TCG `:Effect`."""

    summary: str = Field(
        min_length=5,
        max_length=240,
        description="Concise English summary of what this effect does mechanically.",
    )
    confidence: Literal["high", "medium", "low"] = "high"
    mechanics: list[MechanicApplication] = Field(default_factory=list)
    produces_states: list[StateLink] = Field(default_factory=list)
    requires_states: list[StateRequirement] = Field(default_factory=list)
    grants_keywords: list[KeywordGrant] = Field(default_factory=list)
    counters_keywords: list[KeywordCounter] = Field(default_factory=list)
    counters_states: list[GameStateCode] = Field(default_factory=list)


def build_taxonomy_prompt_reference() -> str:
    """Render compact closed-vocabulary reference for LLM distillation prompts."""
    mech_lines = [f"- {code.value}: {desc}" for code, (_, desc) in MECHANIC_DEFINITIONS.items()]
    state_lines = [f"- {code.value}: {desc}" for code, desc in GAMESTATE_DEFINITIONS.items()]
    kw_list = ", ".join(k.value for k in KeywordName)
    return (
        "ALLOWED MECHANIC CODES:\n"
        + "\n".join(mech_lines)
        + "\n\nALLOWED GAME STATE CODES:\n"
        + "\n".join(state_lines)
        + f"\n\nALLOWED KEYWORDS: {kw_list}"
    )
