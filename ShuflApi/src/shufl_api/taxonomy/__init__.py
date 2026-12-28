"""Closed Gundam TCG semantic taxonomy for deterministic synergy & counter discovery."""

from shufl_api.taxonomy.gundam_tcg import (
    GAMESTATE_DEFINITIONS,
    MECHANIC_DEFINITIONS,
    DistilledEffectSchema,
    GameStateCode,
    KeywordCounter,
    KeywordGrant,
    KeywordName,
    MechanicApplication,
    MechanicCode,
    StateLink,
    StateRequirement,
    build_taxonomy_prompt_reference,
)

__all__ = [
    "GAMESTATE_DEFINITIONS",
    "MECHANIC_DEFINITIONS",
    "DistilledEffectSchema",
    "GameStateCode",
    "KeywordCounter",
    "KeywordGrant",
    "KeywordName",
    "MechanicApplication",
    "MechanicCode",
    "StateLink",
    "StateRequirement",
    "build_taxonomy_prompt_reference",
]
