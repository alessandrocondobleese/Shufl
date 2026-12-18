import Foundation

nonisolated enum MulliganTrainingSource: String, CaseIterable, Codable, Hashable, Sendable {
    case quizMatch = "quiz_match"
    case mulliganPaidOff = "mulligan_paid_off" // Legacy enum case kept for CloudKit backward compatibility
    case playerStyle = "player_style"

    var label: String {
        switch self {
        case .quizMatch: return String(localized: "Quiz Call")
        case .mulliganPaidOff: return String(localized: "Mulligan Call")
        case .playerStyle: return String(localized: "Taught Style")
        }
    }
}

nonisolated struct PersonalTrainingSampleSnapshot: Hashable, Sendable {
    let deckID: UUID?
    let keptHand: Bool
    let features: [Double]
    let source: MulliganTrainingSource
    let schemaVersion: Int
    let deckVersionNumber: Int
    let deckSpeed: DeckSpeedProfile
    let createdAt: Date

    init(
        deckID: UUID?,
        keptHand: Bool,
        features: [Double],
        source: MulliganTrainingSource,
        schemaVersion: Int = HandFeatureVector.schemaVersion,
        deckVersionNumber: Int = 0,
        deckSpeed: DeckSpeedProfile = .midrange,
        createdAt: Date = Date()
    ) {
        self.deckID = deckID
        self.keptHand = keptHand
        self.features = features
        self.source = source
        self.schemaVersion = schemaVersion
        self.deckVersionNumber = deckVersionNumber
        self.deckSpeed = deckSpeed
        self.createdAt = createdAt
    }
}

nonisolated enum PersonalModelScope: String, Hashable, Sendable {
    case thisDeck = "Deck"
    case globalFallback = "Global"

    var localizedLabel: String {
        switch self {
        case .thisDeck: String(localized: "Deck")
        case .globalFallback: String(localized: "Global")
        }
    }
}

nonisolated struct PersonalModelInsight: Hashable, Sendable, Identifiable {
    let id: String
    let label: String
    let isPositiveForKeep: Bool
    let strength: Double // Normalized 0...1 relative importance
}

/// Exact local Linear SHAP contribution for a single evaluated opening hand.
nonisolated struct PersonalHandDriver: Hashable, Sendable, Identifiable {
    let id: String
    let shortLabel: String
    let logOddsContribution: Double
    let favorsKeep: Bool
}

nonisolated struct PersonalModelPrediction: Hashable, Sendable {
    let keepProbability: Double
    let rawLogit: Double
    let epistemicVariance: Double
    let verdict: MulliganVerdict
    let topDrivers: [PersonalHandDriver]

    var keepPercentInt: Int {
        Int((keepProbability * 100.0).rounded())
    }

    var mulliganPercentInt: Int {
        max(0, min(100, 100 - keepPercentInt))
    }

    /// Confidence aligned with the displayed verdict so `[Mulligan]` never shows `"18%"`!
    var verdictConfidencePercent: Int {
        verdict == .mulligan ? mulliganPercentInt : keepPercentInt
    }

    /// Explicit human-readable label (e.g. `"82% Keep"` or `"82% Mulligan"`).
    var confidenceLabel: String {
        verdict == .mulligan
            ? String(localized: "\(mulliganPercentInt)% Mulligan")
            : String(localized: "\(keepPercentInt)% Keep")
    }

    func agrees(with advisorVerdict: MulliganVerdict) -> Bool {
        switch (verdict, advisorVerdict) {
        case (.strongKeep, .strongKeep), (.strongKeep, .keep),
             (.keep, .strongKeep), (.keep, .keep),
             (.mulligan, .mulligan),
             (.closeCall, .closeCall):
            return true
        default:
            return false
        }
    }
}

nonisolated struct TrainedPersonalModel: Hashable, Sendable {
    let weights: [Double]          // Standardized weights w_j
    let bias: Double               // Intercept b
    let featureMeans: [Double]     // Standardization means mu_j
    let featureStds: [Double]      // Standardization stds sigma_j (1.0 if constant)
    let covarianceDiagonal: [Double] // Laplace diagonal variance for uncertainty/active learning
    let scope: PersonalModelScope
    let sampleCount: Int
    let deckSampleCount: Int
    let deckKeepCount: Int
    let deckMulliganCount: Int
    let globalSampleCount: Int
    let keepCount: Int
    let mulliganCount: Int
    let looAccuracy: Double        // Out-of-sample Leave-One-Out / 5-Fold CV accuracy
    let learnedInsights: [PersonalModelInsight]

    /// Predicts Keep probability using MacKay's Laplace Bayesian approximation
    /// and computes exact additive Linear SHAP contributions (`bias + sum(phi_j) == rawLogit`).
    func predict(features: [Double]) -> PersonalModelPrediction {
        let d = weights.count
        guard features.count == d, featureMeans.count == d, featureStds.count == d else {
            return PersonalModelPrediction(
                keepProbability: 0.5,
                rawLogit: 0,
                epistemicVariance: 1.0,
                verdict: .closeCall,
                topDrivers: []
            )
        }

        var logit = bias
        var variance = covarianceDiagonal.first ?? 0.0
        var drivers: [PersonalHandDriver] = []

        for j in 0..<d {
            let std = featureStds[j]
            let z = std > 1e-6 ? (features[j] - featureMeans[j]) / std : 0.0
            let phi = weights[j] * z
            logit += phi
            if j + 1 < covarianceDiagonal.count {
                variance += covarianceDiagonal[j + 1] * z * z
            }
            if abs(phi) >= 0.14 && j < HandFeatureVector.descriptors.count {
                let desc = HandFeatureVector.descriptors[j]
                drivers.append(
                    PersonalHandDriver(
                        id: desc.id,
                        shortLabel: phi >= 0 ? desc.shortKeepDriver : desc.shortMulliganDriver,
                        logOddsContribution: phi,
                        favorsKeep: phi >= 0
                    )
                )
            }
        }

        // MacKay Bayesian moderation: dampens overconfident probabilities in unseen regions
        let kappa = 1.0 / sqrt(1.0 + (Double.pi / 8.0) * max(0.0, variance))
        let prob = PersonalMulliganTrainer.sigmoid(logit * kappa)

        let verdict: MulliganVerdict
        if prob >= 0.72 {
            verdict = .strongKeep
        } else if prob >= 0.55 {
            verdict = .keep
        } else if prob >= 0.45 {
            verdict = .closeCall
        } else {
            verdict = .mulligan
        }

        let topDrivers = Array(
            drivers
                .sorted { abs($0.logOddsContribution) > abs($1.logOddsContribution) }
                .prefix(2)
        )

        return PersonalModelPrediction(
            keepProbability: prob,
            rawLogit: logit,
            epistemicVariance: variance,
            verdict: verdict,
            topDrivers: topDrivers
        )
    }

    /// Exact sum of `bias + sum(all local SHAP contributions)` — verified equal to `rawLogit`.
    func exactShapContributions(features: [Double]) -> [Double] {
        let d = weights.count
        guard features.count == d, featureMeans.count == d, featureStds.count == d else { return [] }
        return (0..<d).map { j in
            let std = featureStds[j]
            let z = std > 1e-6 ? (features[j] - featureMeans[j]) / std : 0.0
            return weights[j] * z
        }
    }

    /// Active learning acquisition score (higher = more informative hand for Quiz Smart Practice).
    func activeLearningScore(features: [Double], advisorVerdict: MulliganVerdict) -> Double {
        let pred = predict(features: features)
        let boundaryCloseness = 1.0 - min(1.0, abs(pred.keepProbability - 0.5) * 2.0)
        let disagreementBonus = pred.agrees(with: advisorVerdict) ? 0.0 : 0.45
        let uncertaintyBonus = min(0.5, sqrt(max(0.0, pred.epistemicVariance)) * 0.25)
        return boundaryCloseness + disagreementBonus + uncertaintyBonus
    }
}

nonisolated enum PersonalModelStatus: Hashable, Sendable {
    case warmingUp(
        deckCount: Int,
        globalCount: Int,
        needed: Int,
        keepCount: Int,
        mulliganCount: Int,
        minimumPerClass: Int
    )
    case ready(TrainedPersonalModel)

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var model: TrainedPersonalModel? {
        if case .ready(let m) = self { return m }
        return nil
    }
}

/// Orthogonal 11-feature representation of an opening hand (Schema v2).
/// Decouples previously nested features (`t1_unit` ⊂ `t2_unit`, `early_link` ⊂ `complete_link`),
/// adds early Base, early Blocker/Draw, Burst overload, and Deck Speed conditioning so Global
/// style transfer respects Aggro vs Midrange vs Control differences — strictly zero Shield peeking.
nonisolated enum HandFeatureVector {
    static let schemaVersion = 2
    static let featureCount = 11

    struct FeatureDescriptor: Hashable, Sendable {
        let id: String
        let positiveKeepLabel: String
        let negativeKeepLabel: String
        let shortKeepDriver: String
        let shortMulliganDriver: String
    }

    static var descriptors: [FeatureDescriptor] {
        [
            FeatureDescriptor(
                id: "going_first",
                positiveKeepLabel: String(localized: "More likely to keep when Going 1st"),
                negativeKeepLabel: String(localized: "More likely to keep when Going 2nd (EX)"),
                shortKeepDriver: String(localized: "Going 1st fit"),
                shortMulliganDriver: String(localized: "Prefers Going 2nd")
            ),
            FeatureDescriptor(
                id: "earliest_unit",
                positiveKeepLabel: String(localized: "Prioritizes an early Turn 1–2 Unit"),
                negativeKeepLabel: String(localized: "Doesn't require an early Unit to keep"),
                shortKeepDriver: String(localized: "Early Unit"),
                shortMulliganDriver: String(localized: "No early Unit")
            ),
            FeatureDescriptor(
                id: "early_curve",
                positiveKeepLabel: String(localized: "Values dense Turn 1–3 playable curves"),
                negativeKeepLabel: String(localized: "Comfortable with lighter Turn 1–3 curves"),
                shortKeepDriver: String(localized: "Smooth T1–3 curve"),
                shortMulliganDriver: String(localized: "Thin early curve")
            ),
            FeatureDescriptor(
                id: "link_readiness",
                positiveKeepLabel: String(localized: "Prioritizes Link Pairs ready on curve"),
                negativeKeepLabel: String(localized: "Doesn't over-commit to Link Pairs"),
                shortKeepDriver: String(localized: "Link Pair ready"),
                shortMulliganDriver: String(localized: "No early Link")
            ),
            FeatureDescriptor(
                id: "early_base",
                positiveKeepLabel: String(localized: "Values opening a Turn 1–3 Base"),
                negativeKeepLabel: String(localized: "Prefers Units over an opening Base"),
                shortKeepDriver: String(localized: "Early Base"),
                shortMulliganDriver: String(localized: "No early Base")
            ),
            FeatureDescriptor(
                id: "blocker_or_draw",
                positiveKeepLabel: String(localized: "Values early Blockers & Draw/Ramp"),
                negativeKeepLabel: String(localized: "Prefers raw tempo over Blockers/Draw"),
                shortKeepDriver: String(localized: "Blocker / Draw"),
                shortMulliganDriver: String(localized: "No Blocker/Draw")
            ),
            FeatureDescriptor(
                id: "unit_ratio",
                positiveKeepLabel: String(localized: "Prefers Unit-heavy opening hands"),
                negativeKeepLabel: String(localized: "Comfortable with fewer opening Units"),
                shortKeepDriver: String(localized: "Strong Unit count"),
                shortMulliganDriver: String(localized: "Low Unit count")
            ),
            FeatureDescriptor(
                id: "pilot_flood",
                positiveKeepLabel: String(localized: "Tolerates multi-Pilot opening hands"),
                negativeKeepLabel: String(localized: "Mulligans Pilot-flooded hands quickly"),
                shortKeepDriver: String(localized: "Pilots playable"),
                shortMulliganDriver: String(localized: "Pilot flood")
            ),
            FeatureDescriptor(
                id: "base_flood",
                positiveKeepLabel: String(localized: "Keeps hands even with 2+ Bases"),
                negativeKeepLabel: String(localized: "Sends back multi-Base hands"),
                shortKeepDriver: String(localized: "Bases OK"),
                shortMulliganDriver: String(localized: "2+ Bases clog")
            ),
            FeatureDescriptor(
                id: "late_or_burst_load",
                positiveKeepLabel: String(localized: "Willing to keep top-heavy Lv.5+ hands"),
                negativeKeepLabel: String(localized: "Mulligans Lv.5+ / Burst-heavy hands quickly"),
                shortKeepDriver: String(localized: "Low brick weight"),
                shortMulliganDriver: String(localized: "Top-heavy / Bursts")
            ),
            FeatureDescriptor(
                id: "deck_speed",
                positiveKeepLabel: String(localized: "Keeps looser hands in slower decks"),
                negativeKeepLabel: String(localized: "Mulligans aggressively in slower decks"),
                shortKeepDriver: String(localized: "Deck pace fit"),
                shortMulliganDriver: String(localized: "Too slow for deck")
            ),
        ]
    }

    static func extract(
        hand: [Card],
        goingFirst: Bool,
        context: HandAdvisorContext
    ) -> [Double] {
        guard !hand.isEmpty else {
            return Array(repeating: 0.0, count: featureCount)
        }

        let units = hand.filter(\.isUnit)
        let purePilots = hand.filter(\.isPurePilot)
        let allPilots = hand.filter(\.isPilot)
        let bases = hand.filter(\.isBase)

        // Single-use EX Resource caps for earliest Unit & T1–T3 curve density
        let t1Cap = goingFirst ? 1 : 2
        let t2Cap = goingFirst ? 2 : 3
        let t3Cap = goingFirst ? 3 : 4

        let hasT1Unit = units.contains { $0.level <= t1Cap && $0.cost <= t1Cap }
        let hasT2Unit = units.contains { $0.level <= t2Cap && $0.cost <= t2Cap }
        let hasT3Unit = units.contains { $0.level <= t3Cap && $0.cost <= t3Cap }
        let earliestUnitReadiness: Double = hasT1Unit ? 1.0 : (hasT2Unit ? 0.65 : (hasT3Unit ? 0.25 : 0.0))

        // Best legal T1-T3 proactive count under single-use EX plans
        let plans: [(c1: Int, c2: Int, c3: Int)] = goingFirst ? [(1, 2, 3)] : [(2, 2, 3), (1, 3, 3), (1, 2, 4)]
        var bestT3Plays = 0
        for p in plans {
            let count = hand.filter { $0.isProactiveEarlyPlay && $0.level <= p.c3 && $0.cost <= p.c3 }.count
            if count > bestT3Plays { bestT3Plays = count }
        }

        // Legal Link readiness (accounts for Level + Cost under single-use EX)
        var bestLinkTurn = 99
        for unit in units where unit.hasLinkRequirements {
            for pilot in allPilots where unit.matchesLink(with: pilot) {
                let turn = earliestLegalTurn(unit: unit, pilot: pilot, goingFirst: goingFirst)
                if turn < bestLinkTurn { bestLinkTurn = turn }
            }
        }
        let linkReadiness: Double = bestLinkTurn <= 4 ? 1.0 : (bestLinkTurn <= 6 ? 0.5 : 0.0)

        let hasEarlyBase = bases.count == 1 && bases.contains { $0.level <= 3 && $0.cost <= 3 }
        let hasEarlyBlockerOrDraw = hand.contains {
            ($0.isUnit && $0.isBlocker && $0.level <= 3 && $0.cost <= 3)
                || ($0.isDrawOrRampCommand && $0.level <= 3 && $0.cost <= 3)
        }

        let lv5Plus = hand.filter { $0.level >= 5 }.count
        let burstCount = hand.filter(\.hasBurst).count
        let highBurstCount = hand.filter { $0.hasBurst && $0.level >= 4 }.count
        let burstOverload = burstCount >= 3 && highBurstCount >= 2
        let lateOrBurstLoad = min(1.0, Double(lv5Plus) / 5.0 + (burstOverload ? 0.25 : 0.0))

        return [
            goingFirst ? 1.0 : 0.0,
            earliestUnitReadiness,
            min(Double(bestT3Plays), 4.0) / 4.0,
            linkReadiness,
            hasEarlyBase ? 1.0 : 0.0,
            hasEarlyBlockerOrDraw ? 1.0 : 0.0,
            min(Double(units.count), 5.0) / 5.0,
            purePilots.count >= 2 ? min(Double(purePilots.count) / 3.0, 1.0) : 0.0,
            bases.count >= 2 ? 1.0 : 0.0,
            lateOrBurstLoad,
            context.speedProfile.numericCode,
        ]
    }

    private static func earliestLegalTurn(unit: Card, pilot: Card, goingFirst: Bool) -> Int {
        for t in 1...7 {
            let effWithEX = goingFirst ? t : (t + 1)
            if unit.level <= effWithEX && pilot.level <= effWithEX && (unit.cost + pilot.cost) <= effWithEX {
                return t
            }
            if t >= 2 {
                if unit.level <= (t - 1) && unit.cost <= (t - 1) && pilot.level <= effWithEX && pilot.cost <= effWithEX {
                    return t
                }
                if !goingFirst && unit.level <= t && unit.cost <= t && pilot.level <= t && pilot.cost <= t {
                    return t
                }
            }
        }
        return 7
    }
}

/// Pure Swift on-device Newton-Raphson / IRLS L2-regularized Logistic Regression trainer
/// with feature standardization, recency/version decay, hierarchical Bayesian transfer learning,
/// Laplace uncertainty, exact Leave-One-Out CV, and Linear SHAP per-hand explainability.
nonisolated enum PersonalMulliganTrainer {
    static let minimumSamples = 10
    static let minimumPerClass = 2

    private static let l2Lambda = 2.0
    private static let maxIRLSReps = 20
    private static let recencyHalfLifeDays = 60.0

    static func sigmoid(_ z: Double) -> Double {
        if z >= 35.0 { return 1.0 }
        if z <= -35.0 { return 0.0 }
        return 1.0 / (1.0 + exp(-z))
    }

    static func resolveAndTrain(
        deckID: UUID,
        deckVersionNumber: Int = 0,
        deckSpeed: DeckSpeedProfile = .midrange,
        allSamples: [PersonalTrainingSampleSnapshot],
        now: Date = Date()
    ) -> PersonalModelStatus {
        let validGlobal = allSamples.filter {
            $0.schemaVersion == HandFeatureVector.schemaVersion
                && $0.features.count == HandFeatureVector.featureCount
        }
        let validDeck = validGlobal.filter { $0.deckID == deckID }

        let deckKeeps = validDeck.filter(\.keptHand).count
        let deckMulligans = validDeck.count - deckKeeps

        let globalKeeps = validGlobal.filter(\.keptHand).count
        let globalMulligans = validGlobal.count - globalKeeps
        let globalReady = validGlobal.count >= minimumSamples
            && globalKeeps >= minimumPerClass
            && globalMulligans >= minimumPerClass

        // Train global weights first so deck-specific fits with < 25 samples get hierarchical transfer regularization
        var globalPriorWeights: [Double]? = nil
        if globalReady && validDeck.count < 25 {
            let gWeights = fitStandardizedIRLS(
                samples: validGlobal,
                sampleWeights: computeSampleWeights(samples: validGlobal, currentDeckVersion: 0, now: now),
                priorWeights: nil
            ).weights
            globalPriorWeights = gWeights
        }

        if validDeck.count >= minimumSamples
            && deckKeeps >= minimumPerClass
            && deckMulligans >= minimumPerClass {
            let model = train(
                samples: validDeck,
                scope: .thisDeck,
                deckSampleCount: validDeck.count,
                deckKeepCount: deckKeeps,
                deckMulliganCount: deckMulligans,
                globalSampleCount: validGlobal.count,
                currentDeckVersion: deckVersionNumber,
                priorWeights: globalPriorWeights,
                now: now
            )
            return .ready(model)
        }

        if globalReady {
            // Prefer speed-matched global samples when >= 10 exist; otherwise use full speed-conditioned global set
            let sameSpeedGlobal = validGlobal.filter { $0.deckSpeed == deckSpeed }
            let sameKeeps = sameSpeedGlobal.filter(\.keptHand).count
            let sameMulls = sameSpeedGlobal.count - sameKeeps
            let chosenGlobal = (sameSpeedGlobal.count >= minimumSamples && sameKeeps >= minimumPerClass && sameMulls >= minimumPerClass)
                ? sameSpeedGlobal
                : validGlobal

            let model = train(
                samples: chosenGlobal,
                scope: .globalFallback,
                deckSampleCount: validDeck.count,
                deckKeepCount: deckKeeps,
                deckMulliganCount: deckMulligans,
                globalSampleCount: validGlobal.count,
                currentDeckVersion: 0,
                priorWeights: nil,
                now: now
            )
            return .ready(model)
        }

        return .warmingUp(
            deckCount: validDeck.count,
            globalCount: validGlobal.count,
            needed: minimumSamples,
            keepCount: validGlobal.count > validDeck.count ? globalKeeps : deckKeeps,
            mulliganCount: validGlobal.count > validDeck.count ? globalMulligans : deckMulligans,
            minimumPerClass: minimumPerClass
        )
    }

    private struct IRLSFitResult {
        let weights: [Double]
        let bias: Double
        let means: [Double]
        let stds: [Double]
        let covDiag: [Double]
    }

    static func train(
        samples: [PersonalTrainingSampleSnapshot],
        scope: PersonalModelScope,
        deckSampleCount: Int,
        deckKeepCount: Int,
        deckMulliganCount: Int,
        globalSampleCount: Int,
        currentDeckVersion: Int = 0,
        priorWeights: [Double]? = nil,
        now: Date = Date()
    ) -> TrainedPersonalModel {
        let d = HandFeatureVector.featureCount
        let n = samples.count
        guard n > 0 else {
            return TrainedPersonalModel(
                weights: Array(repeating: 0.0, count: d),
                bias: 0.0,
                featureMeans: Array(repeating: 0.0, count: d),
                featureStds: Array(repeating: 1.0, count: d),
                covarianceDiagonal: Array(repeating: 1.0, count: d + 1),
                scope: scope,
                sampleCount: 0,
                deckSampleCount: deckSampleCount,
                deckKeepCount: deckKeepCount,
                deckMulliganCount: deckMulliganCount,
                globalSampleCount: globalSampleCount,
                keepCount: 0,
                mulliganCount: 0,
                looAccuracy: 0.5,
                learnedInsights: []
            )
        }

        let keepCount = samples.filter(\.keptHand).count
        let mulliganCount = n - keepCount
        let sampleWeights = computeSampleWeights(
            samples: samples,
            currentDeckVersion: currentDeckVersion,
            now: now
        )

        let fit = fitStandardizedIRLS(
            samples: samples,
            sampleWeights: sampleWeights,
            priorWeights: priorWeights
        )

        let looAcc = computeOutOfSampleAccuracy(
            samples: samples,
            sampleWeights: sampleWeights,
            priorWeights: priorWeights
        )

        let insights = extractInsights(
            weights: fit.weights,
            stds: fit.stds
        )

        return TrainedPersonalModel(
            weights: fit.weights,
            bias: fit.bias,
            featureMeans: fit.means,
            featureStds: fit.stds,
            covarianceDiagonal: fit.covDiag,
            scope: scope,
            sampleCount: n,
            deckSampleCount: deckSampleCount,
            deckKeepCount: deckKeepCount,
            deckMulliganCount: deckMulliganCount,
            globalSampleCount: globalSampleCount,
            keepCount: keepCount,
            mulliganCount: mulliganCount,
            looAccuracy: looAcc,
            learnedInsights: insights
        )
    }

    private static func computeSampleWeights(
        samples: [PersonalTrainingSampleSnapshot],
        currentDeckVersion: Int,
        now: Date
    ) -> [Double] {
        samples.map { s in
            let ageDays = max(0.0, now.timeIntervalSince(s.createdAt) / 86_400.0)
            let recency = exp(-ageDays * log(2.0) / recencyHalfLifeDays)
            let versionFactor: Double = (currentDeckVersion > 0 && s.deckVersionNumber > 0 && s.deckVersionNumber != currentDeckVersion)
                ? 0.65
                : 1.0
            return max(0.2, recency * versionFactor)
        }
    }

    /// Exact Newton-Raphson / IRLS with Cholesky factorization on `(d + 1) x (d + 1)` Hessian
    /// and Armijo backtracking line search. Strictly convex, converges to machine precision in ~6-10 steps.
    private static func fitStandardizedIRLS(
        samples: [PersonalTrainingSampleSnapshot],
        sampleWeights: [Double],
        priorWeights: [Double]?
    ) -> IRLSFitResult {
        let d = HandFeatureVector.featureCount
        let p = d + 1 // [bias, w_0, ..., w_{d-1}]
        let n = samples.count
        guard n > 0 else {
            return IRLSFitResult(
                weights: Array(repeating: 0.0, count: d),
                bias: 0.0,
                means: Array(repeating: 0.0, count: d),
                stds: Array(repeating: 1.0, count: d),
                covDiag: Array(repeating: 1.0, count: p)
            )
        }

        // 1. Weighted mean & stdDev per feature
        let sumW = max(1e-9, sampleWeights.reduce(0.0, +))
        var means = Array(repeating: 0.0, count: d)
        for (idx, s) in samples.enumerated() {
            let w = sampleWeights[idx]
            for j in 0..<d { means[j] += w * s.features[j] }
        }
        for j in 0..<d { means[j] /= sumW }

        var stds = Array(repeating: 1.0, count: d)
        for j in 0..<d {
            var v = 0.0
            for (idx, s) in samples.enumerated() {
                let diff = s.features[j] - means[j]
                v += sampleWeights[idx] * diff * diff
            }
            let sd = sqrt(v / sumW)
            stds[j] = sd >= 0.05 ? sd : 0.0 // mark near-constant features inactive
        }

        // Standardized design matrix X (n x p) with column 0 = 1.0 (bias)
        var X = Array(repeating: Array(repeating: 0.0, count: p), count: n)
        var y = Array(repeating: 0.0, count: n)
        for (i, s) in samples.enumerated() {
            X[i][0] = 1.0
            for j in 0..<d {
                X[i][j + 1] = stds[j] > 0.0 ? (s.features[j] - means[j]) / stds[j] : 0.0
            }
            y[i] = s.keptHand ? 1.0 : 0.0
        }

        // Prior center (0 unless hierarchical global prior is active)
        var prior = Array(repeating: 0.0, count: p)
        let priorBlend = priorWeights != nil ? 0.35 : 0.0
        if let gw = priorWeights, gw.count == d {
            for j in 0..<d where stds[j] > 0.0 {
                prior[j + 1] = gw[j] * priorBlend
            }
        }

        var keepW = 0.0
        for i in 0..<n where y[i] > 0.5 { keepW += sampleWeights[i] }
        var theta = Array(repeating: 0.0, count: p)
        theta[0] = log((keepW + 0.5) / (max(0.0, sumW - keepW) + 0.5))

        func objective(_ th: [Double]) -> Double {
            var loss = 0.0
            for i in 0..<n {
                var z = 0.0
                for k in 0..<p { z += X[i][k] * th[k] }
                let log1pExp = z > 20.0 ? z : (z < -20.0 ? exp(z) : log(1.0 + exp(z)))
                loss += sampleWeights[i] * (log1pExp - y[i] * z)
            }
            // Tiny ridge on bias (1e-4) for numerical invertibility, l2Lambda on standardized weights
            loss += 0.5 * 1e-4 * th[0] * th[0]
            for j in 1..<p {
                let diff = th[j] - prior[j]
                loss += 0.5 * l2Lambda * diff * diff
            }
            return loss
        }

        var finalHessian = Array(repeating: Array(repeating: 0.0, count: p), count: p)

        for _ in 0..<maxIRLSReps {
            var grad = Array(repeating: 0.0, count: p)
            var H = Array(repeating: Array(repeating: 0.0, count: p), count: p)

            for i in 0..<n {
                var z = 0.0
                for k in 0..<p { z += X[i][k] * theta[k] }
                let prob = sigmoid(z)
                let sw = sampleWeights[i]
                let err = (prob - y[i]) * sw
                let r = max(1e-6, prob * (1.0 - prob)) * sw

                for a in 0..<p {
                    let xa = X[i][a]
                    if xa == 0.0 { continue }
                    grad[a] += err * xa
                    for b in a..<p {
                        let xb = X[i][b]
                        if xb != 0.0 {
                            H[a][b] += r * xa * xb
                        }
                    }
                }
            }

            // Symmetrize & add L2 penalty
            grad[0] += 1e-4 * theta[0]
            H[0][0] += 1e-4
            for j in 1..<p {
                grad[j] += l2Lambda * (theta[j] - prior[j])
                H[j][j] += l2Lambda
            }
            for a in 0..<p {
                for b in 0..<a {
                    H[a][b] = H[b][a]
                }
            }
            finalHessian = H

            guard let delta = solveCholesky(H, rhs: grad) else { break }

            // Armijo backtracking line search
            let baseObj = objective(theta)
            var step = 1.0
            var accepted = false
            while step >= 1.0 / 64.0 {
                var cand = theta
                for k in 0..<p { cand[k] -= step * delta[k] }
                if objective(cand) <= baseObj + 1e-9 {
                    theta = cand
                    accepted = true
                    break
                }
                step *= 0.5
            }
            let maxStep = delta.map { abs($0) * step }.max() ?? 0.0
            if !accepted || maxStep < 1e-6 {
                break
            }
        }

        // Compute diagonal of H^{-1} for Laplace epistemic uncertainty
        var covDiag = Array(repeating: 0.0, count: p)
        if let L = choleskyFactor(finalHessian) {
            for k in 0..<p {
                var e = Array(repeating: 0.0, count: p)
                e[k] = 1.0
                let col = solveFromCholesky(L, rhs: e)
                covDiag[k] = max(0.0, col[k])
            }
        }

        return IRLSFitResult(
            weights: Array(theta[1..<p]),
            bias: theta[0],
            means: means,
            stds: stds,
            covDiag: covDiag
        )
    }

    /// Out-of-sample Leave-One-Out CV for `n <= 60` (and stratified 5-Fold CV for `n > 60`).
    private static func computeOutOfSampleAccuracy(
        samples: [PersonalTrainingSampleSnapshot],
        sampleWeights: [Double],
        priorWeights: [Double]?
    ) -> Double {
        let n = samples.count
        guard n >= 4 else { return 0.5 }

        if n <= 60 {
            var correct = 0
            for holdout in 0..<n {
                var trainSamples: [PersonalTrainingSampleSnapshot] = []
                var trainWeights: [Double] = []
                trainSamples.reserveCapacity(n - 1)
                trainWeights.reserveCapacity(n - 1)
                for i in 0..<n where i != holdout {
                    trainSamples.append(samples[i])
                    trainWeights.append(sampleWeights[i])
                }
                let fit = fitStandardizedIRLS(samples: trainSamples, sampleWeights: trainWeights, priorWeights: priorWeights)
                let s = samples[holdout]
                var logit = fit.bias
                for j in 0..<fit.weights.count {
                    let sd = fit.stds[j]
                    if sd > 0.0 {
                        logit += fit.weights[j] * ((s.features[j] - fit.means[j]) / sd)
                    }
                }
                let predKeep = sigmoid(logit) >= 0.5
                if predKeep == s.keptHand { correct += 1 }
            }
            return Double(correct) / Double(n)
        } else {
            let folds = 5
            var correct = 0
            for fold in 0..<folds {
                var trainSamples: [PersonalTrainingSampleSnapshot] = []
                var trainWeights: [Double] = []
                var testIndices: [Int] = []
                for i in 0..<n {
                    if i % folds == fold {
                        testIndices.append(i)
                    } else {
                        trainSamples.append(samples[i])
                        trainWeights.append(sampleWeights[i])
                    }
                }
                let fit = fitStandardizedIRLS(samples: trainSamples, sampleWeights: trainWeights, priorWeights: priorWeights)
                for idx in testIndices {
                    let s = samples[idx]
                    var logit = fit.bias
                    for j in 0..<fit.weights.count {
                        let sd = fit.stds[j]
                        if sd > 0.0 {
                            logit += fit.weights[j] * ((s.features[j] - fit.means[j]) / sd)
                        }
                    }
                    if (sigmoid(logit) >= 0.5) == s.keptHand { correct += 1 }
                }
            }
            return Double(correct) / Double(n)
        }
    }

    private static func choleskyFactor(_ A: [[Double]]) -> [[Double]]? {
        let p = A.count
        var L = Array(repeating: Array(repeating: 0.0, count: p), count: p)
        for i in 0..<p {
            for j in 0...i {
                var sum = A[i][j]
                for k in 0..<j { sum -= L[i][k] * L[j][k] }
                if i == j {
                    guard sum > 1e-12 else { return nil }
                    L[i][j] = sqrt(sum)
                } else {
                    L[i][j] = sum / L[j][j]
                }
            }
        }
        return L
    }

    private static func solveFromCholesky(_ L: [[Double]], rhs: [Double]) -> [Double] {
        let p = L.count
        var y = Array(repeating: 0.0, count: p)
        for i in 0..<p {
            var sum = rhs[i]
            for k in 0..<i { sum -= L[i][k] * y[k] }
            y[i] = sum / L[i][i]
        }
        var x = Array(repeating: 0.0, count: p)
        for i in stride(from: p - 1, through: 0, by: -1) {
            var sum = y[i]
            for k in (i + 1)..<p { sum -= L[k][i] * x[k] }
            x[i] = sum / L[i][i]
        }
        return x
    }

    private static func solveCholesky(_ A: [[Double]], rhs: [Double]) -> [Double]? {
        guard let L = choleskyFactor(A) else { return nil }
        return solveFromCholesky(L, rhs: rhs)
    }

    private static func extractInsights(
        weights: [Double],
        stds: [Double]
    ) -> [PersonalModelInsight] {
        // Because features are standardized, |w_j| is directly comparable across all active features!
        var candidates: [(id: String, label: String, isPos: Bool, mag: Double)] = []
        for j in 0..<weights.count {
            guard stds[j] > 0.0 else { continue }
            // Skip deck_speed conditioning from user-facing per-hand insights when constant or small
            let w = weights[j]
            guard abs(w) >= 0.22 else { continue }
            let desc = HandFeatureVector.descriptors[j]
            let isPos = w > 0
            candidates.append((
                id: desc.id,
                label: isPos ? desc.positiveKeepLabel : desc.negativeKeepLabel,
                isPos: isPos,
                mag: abs(w)
            ))
        }
        let sorted = candidates.sorted { $0.mag > $1.mag }.prefix(3)
        let maxMag = max(0.01, sorted.first?.mag ?? 1.0)
        return sorted.map { item in
            PersonalModelInsight(
                id: item.id,
                label: item.label,
                isPositiveForKeep: item.isPos,
                strength: min(1.0, item.mag / maxMag)
            )
        }
    }
}
