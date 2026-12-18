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
        case .playTurn1: String(localized: "Play on Turn 1")
        case .unitTurn1: String(localized: "Unit on Turn 1")
        case .standardEarlyPlay: String(localized: "Play by Turn 2")
        case .aggroUnitT2: String(localized: "Unit by Turn 2")
        case .linkHunter: String(localized: "Link or Turn 2 Play")
        case .none: String(localized: "Keep Every Hand")
        }
    }

    var shortName: String {
        switch self {
        case .playTurn1: String(localized: "Play T1")
        case .unitTurn1: String(localized: "Unit T1")
        case .standardEarlyPlay: String(localized: "Play by T2")
        case .aggroUnitT2: String(localized: "Unit by T2")
        case .linkHunter: String(localized: "Link / T2")
        case .none: String(localized: "No Mulligan")
        }
    }

    func plainExplanation(goingFirst: Bool) -> String {
        let t1Cap = goingFirst ? String(localized: "Lv.1 / Cost 1") : String(localized: "Lv.≤2 / Cost≤2 (with EX)")
        let t2Cap = goingFirst ? String(localized: "Lv.≤2 / Cost≤2") : String(localized: "Lv.≤3 / Cost≤3 (with EX)")
        switch self {
        case .playTurn1:
            return String(localized: "Keeps opening hands with any \(t1Cap) card to play on Turn 1. Mulligans everything else.")
        case .unitTurn1:
            return String(localized: "Keeps opening hands with a \(t1Cap) Unit for Turn 1. Mulligans everything else.")
        case .standardEarlyPlay:
            return String(localized: "Keeps opening hands with any \(t2Cap) card to play by Turn 2. Mulligans everything else.")
        case .aggroUnitT2:
            return String(localized: "Keeps opening hands with a \(t2Cap) Unit by Turn 2. Mulligans everything else.")
        case .linkHunter:
            return String(localized: "Keeps opening hands with a matching Unit + Pilot Link pair, or any \(t2Cap) play. Mulligans everything else.")
        case .none:
            return String(localized: "Never mulligans—shows your raw opening hand consistency.")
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

nonisolated struct PairedSwapSignificance: Hashable, Sendable {
    let discordantBaselineOnly: Int // n10
    let discordantCandidateOnly: Int // n01
    let iterations: Int

    /// Exact McNemar standard error for paired CRN binary difference `(candidate - baseline)`.
    var standardError: Double {
        let totalDisc = Double(discordantBaselineOnly + discordantCandidateOnly)
        guard iterations > 0, totalDisc > 0 else { return 0 }
        return sqrt(totalDisc) / Double(iterations)
    }

    var zScore: Double {
        let totalDisc = Double(discordantBaselineOnly + discordantCandidateOnly)
        guard totalDisc > 0 else { return 0 }
        return abs(Double(discordantCandidateOnly - discordantBaselineOnly)) / sqrt(totalDisc)
    }

    /// True when the paired McNemar test is significant at 95% confidence (`|z| >= 1.96`).
    var isSignificant: Bool {
        zScore >= 1.96
    }
}

nonisolated struct WhatIfSwapReport: Hashable, Sendable {
    let cutCard: Card
    let addCard: Card
    let swapCount: Int
    let baseline: MonteCarloReport
    let candidate: MonteCarloReport
    let brickSig: PairedSwapSignificance?
    let t2PlayableSig: PairedSwapSignificance?
    let t3PlayableSig: PairedSwapSignificance?
    let t3LinkSig: PairedSwapSignificance?
    let mulliganSig: PairedSwapSignificance?

    init(
        cutCard: Card,
        addCard: Card,
        swapCount: Int,
        baseline: MonteCarloReport,
        candidate: MonteCarloReport,
        brickSig: PairedSwapSignificance? = nil,
        t2PlayableSig: PairedSwapSignificance? = nil,
        t3PlayableSig: PairedSwapSignificance? = nil,
        t3LinkSig: PairedSwapSignificance? = nil,
        mulliganSig: PairedSwapSignificance? = nil
    ) {
        self.cutCard = cutCard
        self.addCard = addCard
        self.swapCount = swapCount
        self.baseline = baseline
        self.candidate = candidate
        self.brickSig = brickSig
        self.t2PlayableSig = t2PlayableSig
        self.t3PlayableSig = t3PlayableSig
        self.t3LinkSig = t3LinkSig
        self.mulliganSig = mulliganSig
    }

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
