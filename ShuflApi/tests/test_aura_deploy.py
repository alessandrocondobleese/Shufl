"""Unit tests for AuraDB Free clustering fallback and Render deployment configuration."""

from __future__ import annotations

from shufl_api.config import Settings
from shufl_api.meta.archetype_clustering import compute_python_jaccard_clusters


def test_python_jaccard_fallback_separates_archetypes_cleanly() -> None:
    # 6 synthetic decks: 3 Blue decks and 3 Green decks with realistic flex variations
    decks = {
        "b1": {"B1": 4.0, "B2": 4.0, "B3": 4.0, "B4": 4.0, "F1": 2.0},
        "b2": {"B1": 4.0, "B2": 4.0, "B3": 4.0, "B4": 4.0, "F2": 2.0},
        "b3": {"B1": 4.0, "B2": 4.0, "B3": 3.0, "B4": 4.0, "F3": 3.0},
        "g1": {"G1": 4.0, "G2": 4.0, "G3": 4.0, "G4": 4.0, "F4": 2.0},
        "g2": {"G1": 4.0, "G2": 4.0, "G3": 4.0, "G4": 4.0, "F5": 2.0},
        "g3": {"G1": 4.0, "G2": 4.0, "G3": 3.0, "G4": 4.0, "F6": 3.0},
    }
    sim_edges, communities = compute_python_jaccard_clusters(decks, similarity_cutoff=0.30)

    assert len(sim_edges) == 6  # 3 pairs in Blue + 3 pairs in Green, 0 cross-color edges
    assert communities["b1"] == communities["b2"] == communities["b3"]
    assert communities["g1"] == communities["g2"] == communities["g3"]
    assert communities["b1"] != communities["g1"]


def test_cors_origins_parsing() -> None:
    s_all = Settings(cors_origins="*")
    assert s_all.parsed_cors_origins == ["*"]

    s_prod = Settings(cors_origins="https://shufl-web.onrender.com/, http://127.0.0.1:5173 ")
    assert s_prod.parsed_cors_origins == [
        "https://shufl-web.onrender.com",
        "http://127.0.0.1:5173",
    ]
