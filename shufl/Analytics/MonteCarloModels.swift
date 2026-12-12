import Foundation

nonisolated enum MulliganStrategy: String, CaseIterable, Hashable, Sendable, Identifiable {
    case playTurn1
    case unitTurn1
    case standardEarlyPlay
    case aggroUnitT2
    case linkHunter
    case none

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .playTurn1: "Play on Turn 1"
        case .unitTurn1: "Unit on Turn 1"
        case .standardEarlyPlay: "Play by Turn 2"
        case .aggroUnitT2: "Unit by Turn 2"
        case .linkHunter: "Link or Turn 2 Play"
        case .none: "Keep Every Hand"
        }
    }

    var shortName: String {
        switch self {
        case .playTurn1: "Play T1"
        case .unitTurn1: "Unit T1"
        case .standardEarlyPlay: "Play by T2"
        case .aggroUnitT2: "Unit by T2"
        case .linkHunter: "Link / T2"
        case .none: "No Mulligan"
        }
    }

    func plainExplanation(goingFirst: Bool) -> String {
        let t1Cap = goingFirst ? "Lv.1 / Cost 1" : "Lv.≤2 / Cost≤2 (with EX)"
        let t2Cap = goingFirst ? "Lv.≤2 / Cost≤2" : "Lv.≤3 / Cost≤3 (with EX)"
        switch self {
        case .playTurn1:
            return "Keeps opening hands with any \(t1Cap) card to play on Turn 1. Mulligans everything else."
        case .unitTurn1:
            return "Keeps opening hands with a \(t1Cap) Unit for Turn 1. Mulligans everything else."
        case .standardEarlyPlay:
            return "Keeps opening hands with any \(t2Cap) card to play by Turn 2. Mulligans everything else."
        case .aggroUnitT2:
            return "Keeps opening hands with a \(t2Cap) Unit by Turn 2. Mulligans everything else."
        case .linkHunter:
            return "Keeps opening hands with a matching Unit + Pilot Link pair, or any \(t2Cap) play. Mulligans everything else."
        case .none:
            return "Never mulligans—shows your raw opening hand consistency."
        }
    }

    var gpuCode: UInt32 {
        switch self {
        case .none: 0
        case .standardEarlyPlay: 1
        case .aggroUnitT2: 2
        case .linkHunter: 3
        case .playTurn1: 4
        case .unitTurn1: 5
        }
    }
}

nonisolated struct TurnTempoMetrics: Hashable, Sendable, Identifiable {
    let turn: Int
    let effectiveLevel: Int
    let cardsSeen: Int
    let anyPlayableRate: Double
    let unitPlayableRate: Double
    let onCurveLinkRate: Double
    let averagePlayableOptions: Double

    var id: Int { turn }

    var label: String {
        "T\(turn)·L\(effectiveLevel)"
    }
}

nonisolated struct MonteCarloReport: Hashable, Sendable {
    let iterations: Int
    let backendLabel: String
    let elapsedMilliseconds: Double
    let goingFirst: Bool
    let mulliganStrategy: MulliganStrategy
    let rawBrickRate: Double
    let postMulliganBrickRate: Double
    let mulliganTriggerRate: Double
    let turns: [TurnTempoMetrics]
    let empiricalShieldBurstAvg: Double
    let empiricalAtLeastOneBurst: Double
    let empiricalAtLeastTwoBurst: Double

    var brickReduction: Double {
        max(0, rawBrickRate - postMulliganBrickRate)
    }

    func turnMetrics(_ turn: Int) -> TurnTempoMetrics? {
        turns.first(where: { $0.turn == turn })
    }
}

nonisolated struct WhatIfSwapReport: Hashable, Sendable {
    let cutCard: Card
    let addCard: Card
    let swapCount: Int
    let baseline: MonteCarloReport
    let candidate: MonteCarloReport

    var brickDelta: Double {
        candidate.postMulliganBrickRate - baseline.postMulliganBrickRate
    }

    var t2PlayableDelta: Double {
        (candidate.turnMetrics(2)?.anyPlayableRate ?? 0) - (baseline.turnMetrics(2)?.anyPlayableRate ?? 0)
    }

    var t3PlayableDelta: Double {
        (candidate.turnMetrics(3)?.anyPlayableRate ?? 0) - (baseline.turnMetrics(3)?.anyPlayableRate ?? 0)
    }

    var t3LinkDelta: Double {
        (candidate.turnMetrics(3)?.onCurveLinkRate ?? 0) - (baseline.turnMetrics(3)?.onCurveLinkRate ?? 0)
    }

    var mulliganDelta: Double {
        candidate.mulliganTriggerRate - baseline.mulliganTriggerRate
    }
}
