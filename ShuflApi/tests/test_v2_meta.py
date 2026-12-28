"""Unit tests for Layer v2 PMI/NPMI co-occurrence math, slot profiling & playstyle heuristics."""

from __future__ import annotations

from shufl_api.meta.archetype_clustering import infer_playstyle
from shufl_api.meta.cooccurrence import compute_cooccurrence_pairs
from shufl_api.meta.slot_profiler import classify_slot_type


def test_cooccurrence_npmi_rewards_true_archetype_pairs() -> None:
    # 6 decks: 3 Blue decks always pairing A+B, 3 Green decks always pairing C+D,
    # plus a universal staple U in all 6 decks (lift = 1.0 -> PMI = 0 -> filtered out).
    decks = [
        {"weight": 1.5, "cards": {"A": 4, "B": 4, "U": 4}},
        {"weight": 1.0, "cards": {"A": 4, "B": 3, "U": 4}},
        {"weight": 1.0, "cards": {"A": 3, "B": 4, "U": 4}},
        {"weight": 1.5, "cards": {"C": 4, "D": 4, "U": 4}},
        {"weight": 1.0, "cards": {"C": 4, "D": 4, "U": 4}},
        {"weight": 1.0, "cards": {"C": 4, "D": 3, "U": 4}},
    ]
    edges = compute_cooccurrence_pairs(decks, min_support_decks=2, min_npmi=0.05)
    by_pair = {(e["codeA"], e["codeB"]): e for e in edges}

    assert ("A", "B") in by_pair
    assert ("C", "D") in by_pair
    assert by_pair[("A", "B")]["npmi"] == 1.0
    assert by_pair[("A", "B")]["lift"] == 2.0
    # Universal card U has lift 1.0 / PMI 0.0 -> excluded as noise
    assert ("A", "U") not in by_pair
    assert ("C", "U") not in by_pair


def test_slot_classification_thresholds() -> None:
    assert classify_slot_type(0.95) == "core"
    assert classify_slot_type(0.85) == "core"
    assert classify_slot_type(0.70) == "staple"
    assert classify_slot_type(0.40) == "flex"
    assert classify_slot_type(0.10) == "tech"
    assert classify_slot_type(0.02) is None


def test_playstyle_heuristic() -> None:
    assert (
        infer_playstyle(
            avg_cost=2.1,
            avg_level=2.9,
            unit_count=34,
            command_count=6,
            base_count=2,
            blocker_share=0.04,
            ramp_share=0.0,
        )
        == "Aggro"
    )
    assert (
        infer_playstyle(
            avg_cost=3.8,
            avg_level=4.8,
            unit_count=22,
            command_count=12,
            base_count=6,
            blocker_share=0.22,
            ramp_share=0.0,
        )
        == "Control"
    )
    assert (
        infer_playstyle(
            avg_cost=4.2,
            avg_level=5.4,
            unit_count=26,
            command_count=8,
            base_count=4,
            blocker_share=0.05,
            ramp_share=0.18,
        )
        == "Ramp"
    )
