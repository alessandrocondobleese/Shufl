import Foundation

nonisolated enum DeckSpeedProfile: String, Hashable, Sendable {
    case fast = "Fast / Aggro"
    case midrange = "Midrange"
    case control = "Control / Late"

    var localizedName: String {
        switch self {
        case .fast: String(localized: "Fast / Aggro")
        case .midrange: String(localized: "Midrange")
        case .control: String(localized: "Control / Late")
        }
    }

    /// Classifies deck speed strictly using proactive early Units (Lv.1–2) and average level,
    /// so Control decks with cheap Bases/Action Commands aren't misclassified as Aggro.
    static func classify(analytics: DeckAnalyticsReport) -> DeckSpeedProfile {
        let earlyUnits = analytics.levelCurve
            .filter { $0.value <= 2 }
            .reduce(0) { $0 + $1.units }
        if earlyUnits >= 14 || (analytics.averageLevel <= 2.85 && earlyUnits >= 10) {
            return .fast
        }
        if earlyUnits <= 6 || analytics.averageLevel >= 3.70 {
            return .control
        }
        return .midrange
    }

    /// Normalized numeric encoding (`0.0` Fast, `0.5` Midrange, `1.0` Control) for ML context conditioning.
    var numericCode: Double {
        switch self {
        case .fast: return 0.0
        case .midrange: return 0.5
        case .control: return 1.0
        }
    }
}

nonisolated enum MulliganVerdict: String, Hashable, Sendable {
    case strongKeep = "Strong Keep"
    case keep = "Keep"
    case closeCall = "Close Call"
    case mulligan = "Mulligan"

    var localizedName: String {
        switch self {
        case .strongKeep: String(localized: "Strong Keep")
        case .keep: String(localized: "Keep")
        case .closeCall: String(localized: "Close Call")
        case .mulligan: String(localized: "Mulligan")
        }
    }
}

nonisolated enum MulliganQuizChoice: String, CaseIterable, Hashable, Sendable, Identifiable {
    case keep = "Keep"
    case mulligan = "Mulligan"
    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .keep: String(localized: "Keep")
        case .mulligan: String(localized: "Mulligan")
        }
    }
}

nonisolated enum MulliganQuizOutcome: Hashable, Sendable {
    case exactMatch
    case closeCallGood
    case mismatch

    var isCorrect: Bool {
        self != .mismatch
    }
}

nonisolated struct HandAdviceReason: Hashable, Sendable, Identifiable {
    enum Tone: Hashable, Sendable {
        case positive
        case warning
        case neutral
    }

    let id: String
    let text: String
    let tone: Tone
    let sourceTab: String
}

nonisolated struct HandFactorBreakdown: Hashable, Sendable, Identifiable {
    let id: String
    let category: String
    let sourceTab: String
    let summary: String
    let detail: String
    let impactPoints: Int
}

nonisolated struct HandAdvisorContext: Hashable, Sendable {
    let analytics: DeckAnalyticsReport
    let synergy: AdvancedSynergyReport
    let tempoFirst: MonteCarloReport?
    let tempoSecond: MonteCarloReport?
    let matches: MatchAnalyticsReport?
    let speedProfile: DeckSpeedProfile
    let mvpCardStats: [String: RecordSplit]
    let requiredTraitsByCardCode: [String: Set<String>]

    init(
        analytics: DeckAnalyticsReport,
        synergy: AdvancedSynergyReport,
        tempoFirst: MonteCarloReport? = nil,
        tempoSecond: MonteCarloReport? = nil,
        matches: MatchAnalyticsReport? = nil
    ) {
        self.analytics = analytics
        self.synergy = synergy
        self.tempoFirst = tempoFirst
        self.tempoSecond = tempoSecond
        self.matches = matches
        self.speedProfile = DeckSpeedProfile.classify(analytics: analytics)

        // Statistically sound MVP gate: require >= 8 clean deck games, >= 8 games with that MVP,
        // and Wilson 90% lower bound >= 48% to prevent 2-1 noise from skewing Keep verdicts.
        var mvps: [String: RecordSplit] = [:]
        if let matches, matches.overall.total >= 8 {
            for row in matches.keyCards
            where row.record.total >= 8 && row.record.wilsonBounds.lower >= 0.48 {
                mvps[row.cardCode] = row.record
            }
        }
        self.mvpCardStats = mvps

        var reqMap: [String: Set<String>] = [:]
        for row in synergy.traitEnablers {
            reqMap[row.payoffCard.code, default: []].insert(row.requiredTrait)
        }
        self.requiredTraitsByCardCode = reqMap
    }

    func tempoReport(goingFirst: Bool) -> MonteCarloReport? {
        goingFirst ? tempoFirst : tempoSecond
    }
}

nonisolated struct HandEvaluation: Hashable, Sendable {
    let verdict: MulliganVerdict
    let score: Int
    let expectedMulliganScore: Int
    let chanceToImprove: Double
    let deckPercentile: Double
    let headline: String
    let reasons: [HandAdviceReason]
    let breakdown: [HandFactorBreakdown]
    let goingFirst: Bool
    let isPostMulligan: Bool

    var scoreDeltaVsMulligan: Int {
        score - expectedMulliganScore
    }

    func evaluateQuizChoice(_ choice: MulliganQuizChoice) -> MulliganQuizOutcome {
        switch verdict {
        case .strongKeep, .keep:
            return choice == .keep ? .exactMatch : .mismatch
        case .mulligan:
            return choice == .mulligan ? .exactMatch : .mismatch
        case .closeCall:
            return .closeCallGood
        }
    }
}

nonisolated enum HandMulliganAdvisor {
    private static let mulliganSampleCount = 1_500

    /// Fast single-pass screening score (no 3,000 redraw samples) for active-learning Smart Hands selection.
    static func quickScreeningScore(
        hand: [Card],
        unseenPool: [Card],
        goingFirst: Bool,
        context: HandAdvisorContext
    ) -> Int {
        guard !hand.isEmpty else { return 0 }
        let fullDeck = hand + unseenPool
        let compiled = CompiledDeckTable(cards: fullDeck, context: context)
        let handFast = hand.map { compiled.encode($0) }
        let unseenFast = unseenPool.map { compiled.encode($0) }
        let poolStats = compiled.poolStats(for: unseenFast, goingFirst: goingFirst)
        return scoreHandCore(
            hand: handFast[...],
            poolStats: poolStats,
            goingFirst: goingFirst,
            speedProfile: context.speedProfile
        ).total
    }

    /// Evaluates a 5-card opening hand strictly from visible info (`hand` + `unseenPool`),
    /// NEVER inspecting which 6 cards are face-down Shields.
    static func evaluate(
        hand: [Card],
        unseenPool: [Card],
        goingFirst: Bool,
        hasMulliganed: Bool,
        context: HandAdvisorContext
    ) -> HandEvaluation {
        guard !hand.isEmpty else {
            return HandEvaluation(
                verdict: .mulligan,
                score: 0,
                expectedMulliganScore: 50,
                chanceToImprove: 1.0,
                deckPercentile: 0,
                headline: String(localized: "Deal an opening hand to evaluate."),
                reasons: [],
                breakdown: [],
                goingFirst: goingFirst,
                isPostMulligan: hasMulliganed
            )
        }

        // Canonical sort ensures Shield ordering NEVER influences any score, breakdown, or RNG seed.
        let canonicalUnseen = unseenPool.sorted { $0.code < $1.code }
        let fullDeck = (hand + canonicalUnseen).sorted { $0.code < $1.code }

        // Compile deck table once — used by BOTH the current hand and all 1,500 redraw/deck samples
        // so detailed and fast scores are strictly calibrated (zero drift!).
        let compiled = CompiledDeckTable(cards: fullDeck, context: context)
        let handFast = hand.map { compiled.encode($0) }
        let unseenFast = canonicalUnseen.map { compiled.encode($0) }

        let currentPoolStats = compiled.poolStats(for: unseenFast, goingFirst: goingFirst)
        let currentCore = scoreHandCore(
            hand: handFast[...],
            poolStats: currentPoolStats,
            goingFirst: goingFirst,
            speedProfile: context.speedProfile
        )
        let currentScore = currentCore.total

        // Human-readable reasons & per-tab factor breakdown built directly on top of `currentCore`
        let detailed = buildDetailedExplanation(
            hand: hand,
            unseenPool: canonicalUnseen,
            goingFirst: goingFirst,
            context: context,
            core: currentCore
        )

        // Deterministic CR 6-2-1 bottom-5 redraw distribution from the EXACT remaining 45 cards
        let seed = deterministicSeed(hand: hand, unseen: canonicalUnseen, goingFirst: goingFirst)
        var rng = SplitMix64(state: seed)

        let expectedMulliganScore: Double
        let chanceToImprove: Double
        if unseenFast.count >= 5 {
            var sumScore = 0.0
            var improveCount = 0
            var scratch = unseenFast
            let n = scratch.count
            // Post-mulligan unseen pool (remaining 40 + returned 5) has total deck counts minus the new 5
            let deckTotals = compiled.poolStats(for: compiled.encodedDeck, goingFirst: goingFirst)

            for _ in 0..<mulliganSampleCount {
                for i in 0..<5 {
                    let j = i + Int(rng.next() % UInt64(n - i))
                    scratch.swapAt(i, j)
                }
                let redrawSlice = scratch[0..<5]
                let redrawPoolStats = compiled.subtractingHand(redrawSlice, from: deckTotals, goingFirst: goingFirst)
                let s = scoreHandCore(
                    hand: redrawSlice,
                    poolStats: redrawPoolStats,
                    goingFirst: goingFirst,
                    speedProfile: context.speedProfile
                ).total
                sumScore += Double(s)
                if s > currentScore + 3 {
                    improveCount += 1
                }
            }
            expectedMulliganScore = sumScore / Double(mulliganSampleCount)
            chanceToImprove = Double(improveCount) / Double(mulliganSampleCount)
        } else {
            expectedMulliganScore = Double(currentScore)
            chanceToImprove = 0
        }

        // Deck-wide mid-rank percentile (eliminates tie inflation to "Top 1%")
        let deckPercentile: Double
        if compiled.encodedDeck.count >= 5 {
            var strictlyWorse = 0
            var equalCount = 0
            var scratchFull = compiled.encodedDeck
            let nFull = scratchFull.count
            let deckTotals = compiled.poolStats(for: compiled.encodedDeck, goingFirst: goingFirst)

            for _ in 0..<mulliganSampleCount {
                for i in 0..<5 {
                    let j = i + Int(rng.next() % UInt64(nFull - i))
                    scratchFull.swapAt(i, j)
                }
                let sampleSlice = scratchFull[0..<5]
                let samplePoolStats = compiled.subtractingHand(sampleSlice, from: deckTotals, goingFirst: goingFirst)
                let s = scoreHandCore(
                    hand: sampleSlice,
                    poolStats: samplePoolStats,
                    goingFirst: goingFirst,
                    speedProfile: context.speedProfile
                ).total
                if s < currentScore {
                    strictlyWorse += 1
                } else if s == currentScore {
                    equalCount += 1
                }
            }
            deckPercentile = (Double(strictlyWorse) + 0.5 * Double(equalCount)) / Double(mulliganSampleCount)
        } else {
            deckPercentile = 0.5
        }

        // Verdict strictly from calibrated EV edge vs redraw (no causal selection-bias distortion)
        let expectedInt = Int(expectedMulliganScore.rounded())
        let edgeVsMulligan = Double(currentScore) - expectedMulliganScore

        let verdict: MulliganVerdict
        if currentScore >= 72 && (edgeVsMulligan >= 4 || chanceToImprove <= 0.28) {
            verdict = .strongKeep
        } else if currentScore >= 56 && edgeVsMulligan >= -4 && chanceToImprove < 0.62 {
            verdict = .keep
        } else if currentScore < 44 || (edgeVsMulligan <= -8 && chanceToImprove >= 0.62) {
            verdict = .mulligan
        } else if edgeVsMulligan >= 3 && currentScore >= 50 {
            verdict = .keep
        } else if edgeVsMulligan <= -5 && chanceToImprove >= 0.55 {
            verdict = .mulligan
        } else {
            verdict = .closeCall
        }

        var breakdown = detailed.breakdown
        let tempoBaselineNote: String = {
            if let sim = context.tempoReport(goingFirst: goingFirst) {
                let t2Any = sim.turnMetrics(2)?.anyPlayableRate ?? 0
                let t2Unit = sim.turnMetrics(2)?.unitPlayableRate ?? 0
                let orderLabel = goingFirst ? String(localized: "Going 1st") : String(localized: "Going 2nd (EX)")
                return String(localized: "Deck baseline (\(orderLabel)): \(pct(t2Any)) T2 play, \(pct(t2Unit)) T2 Unit. Redrawing 5 from the \(canonicalUnseen.count) unseen cards averages \(expectedInt)/100 (\(pct(chanceToImprove)) to improve).")
            }
            return String(localized: "Redrawing 5 fresh cards from the \(canonicalUnseen.count) unseen cards averages \(expectedInt)/100 (\(pct(chanceToImprove)) to improve).")
        }()
        breakdown.append(
            HandFactorBreakdown(
                id: "tempo-ev",
                category: String(localized: "Mulligan Math & Baseline"),
                sourceTab: String(localized: "Tempo"),
                summary: String(localized: "Avg mulligan: \(expectedInt)/100 (\(pct(chanceToImprove)) to improve)"),
                detail: tempoBaselineNote,
                impactPoints: currentScore - expectedInt
            )
        )

        if let matches = context.matches, matches.overall.total >= 5 {
            var matchParts: [String] = []
            if !detailed.mvpHits.isEmpty {
                let mvps = detailed.mvpHits.joined(separator: ", ")
                matchParts.append(String(localized: "Proven MVP: \(mvps)"))
            }
            if matches.keptHand.total >= 5 && matches.withMulligan.total >= 5 {
                matchParts.append(String(localized: "History: \(pct(matches.keptHand.winRate)) Win Rate on kept hands vs \(pct(matches.withMulligan.winRate)) after mulligans (informational)."))
            }
            if matches.goingFirst.total >= 3 && matches.goingSecond.total >= 3 {
                let orderStr = goingFirst
                    ? String(localized: "Going 1st Win Rate: \(pct(matches.goingFirst.winRate)) (\(matches.goingFirst.recordString))")
                    : String(localized: "Going 2nd Win Rate: \(pct(matches.goingSecond.winRate)) (\(matches.goingSecond.recordString))")
                matchParts.append(orderStr)
            }
            if !matchParts.isEmpty {
                let matchSummary: String = {
                    if detailed.mvpHits.isEmpty {
                        return String(localized: "\(matches.overall.total) clean games tracked")
                    }
                    return detailed.mvpHits.count == 1
                        ? String(localized: "1 MVP card in hand")
                        : String(localized: "\(detailed.mvpHits.count) MVP cards in hand")
                }()
                breakdown.append(
                    HandFactorBreakdown(
                        id: "matches-signal",
                        category: String(localized: "Match History"),
                        sourceTab: String(localized: "Matches"),
                        summary: matchSummary,
                        detail: matchParts.joined(separator: " "),
                        impactPoints: currentCore.mvpPts
                    )
                )
            }
        }

        let headline: String = {
            if hasMulliganed {
                if currentScore >= 68 { return String(localized: "Strong final hand (\(currentScore)/100).") }
                if currentScore >= 50 { return String(localized: "Playable final hand (\(currentScore)/100).") }
                return String(localized: "Rough final hand (\(currentScore)/100) — stabilize with early draws and Shields.")
            }
            let pctImprove = pct(chanceToImprove)
            let orderText = goingFirst ? String(localized: "Going 1st") : String(localized: "Going 2nd (EX)")
            switch verdict {
            case .strongKeep:
                return String(localized: "Keep this hand — only \(pctImprove) chance a mulligan does better.")
            case .keep:
                return String(localized: "Solid keep for \(orderText) — beats your average mulligan.")
            case .closeCall:
                return String(localized: "Borderline hand (\(currentScore) vs \(expectedInt) avg mulligan) — keep if you like this curve.")
            case .mulligan:
                return String(localized: "Send back 5 — \(pctImprove) chance to draw a stronger hand from the \(canonicalUnseen.count) remaining cards.")
            }
        }()

        return HandEvaluation(
            verdict: verdict,
            score: currentScore,
            expectedMulliganScore: expectedInt,
            chanceToImprove: chanceToImprove,
            deckPercentile: deckPercentile,
            headline: headline,
            reasons: Array(detailed.reasons.prefix(3)),
            breakdown: breakdown,
            goingFirst: goingFirst,
            isPostMulligan: hasMulliganed
        )
    }

    /// Exposed for automated parity testing: scores a hand directly with the compiled kernel.
    static func debugFastScore(
        hand: [Card],
        unseenPool: [Card],
        goingFirst: Bool,
        context: HandAdvisorContext
    ) -> Int {
        let canonicalUnseen = unseenPool.sorted { $0.code < $1.code }
        let fullDeck = (hand + canonicalUnseen).sorted { $0.code < $1.code }
        let compiled = CompiledDeckTable(cards: fullDeck, context: context)
        let handFast = hand.map { compiled.encode($0) }
        let unseenFast = canonicalUnseen.map { compiled.encode($0) }
        let poolStats = compiled.poolStats(for: unseenFast, goingFirst: goingFirst)
        return scoreHandCore(
            hand: handFast[...],
            poolStats: poolStats,
            goingFirst: goingFirst,
            speedProfile: context.speedProfile
        ).total
    }

    // MARK: - Single-Source Compiled Scoring Kernel (Zero Drift Between Hand & 1,500 Redraws)

    private struct FastCard {
        let codeID: UInt16
        let level: UInt8
        let cost: UInt8
        let isUnit: Bool
        let isPurePilot: Bool
        let isPilot: Bool
        let isBase: Bool
        let isProactive: Bool
        let isBlocker: Bool
        let isDrawOrRamp: Bool
        let hasBurst: Bool
        let isMVP: Bool
        let linkMask: UInt64
        let isLinkUnit: Bool
        let linkUnitSlot: Int // -1 if not a link unit
        let traitMask: UInt64
        let reqTraitMask: UInt64
    }

    private struct PoolQuickStats {
        let poolSize: Int
        let t2UnitCount: Int
        let t1PlayCount: Int
        let pilotsByLinkSlot: [Int]
    }

    private struct CoreScoreResult {
        let total: Int
        let curvePts: Int
        let oddsPts: Int
        let synergyPts: Int
        let structurePts: Int
        let mvpPts: Int
        let bestEXPlanTurn: Int // 0 = no EX, 1/2/3 = turn EX is spent
        let bestLinkTurn: Int?
        let bestLinkLevel: Int?
        let bestHalfLinkProb: Double
        let traitHitCount: Int
        let t1UnitCount: Int
        let t2UnitCount: Int
        let t3PlayCount: Int
        let t1PlayCount: Int
        let t2PlayCount: Int
        let hasEarlyBase: Bool
        let hasEarlyBlocker: Bool
        let hasEarlyDrawOrRamp: Bool
        let burstOverload: Bool
    }

    private struct CompiledDeckTable {
        let encodedByCode: [String: FastCard]
        let encodedDeck: [FastCard]
        let linkSlotCount: Int

        init(cards: [Card], context: HandAdvisorContext) {
            var uniqueLinkUnits: [Card] = []
            var seenUnit: Set<String> = []
            for card in cards where card.isUnit && card.hasLinkRequirements {
                if seenUnit.insert(card.code).inserted && uniqueLinkUnits.count < 64 {
                    uniqueLinkUnits.append(card)
                }
            }
            self.linkSlotCount = uniqueLinkUnits.count

            // Assign up to 64 relevant trait bits (all traits referenced as payoff requirements)
            var requiredTraitList: [String] = []
            var reqTraitSeen: Set<String> = []
            for set in context.requiredTraitsByCardCode.values {
                for trait in set.sorted() {
                    if reqTraitSeen.insert(trait).inserted && requiredTraitList.count < 64 {
                        requiredTraitList.append(trait)
                    }
                }
            }
            let traitBitByName = Dictionary(uniqueKeysWithValues: requiredTraitList.enumerated().map { ($1, UInt64(1) << UInt64($0)) })

            var map: [String: FastCard] = [:]
            var nextCodeID: UInt16 = 1
            for card in cards where map[card.code] == nil {
                var mask: UInt64 = 0
                var slot = -1
                let isLU = card.isUnit && card.hasLinkRequirements
                if isLU, let idx = uniqueLinkUnits.firstIndex(where: { $0.code == card.code }) {
                    mask = 1 << UInt64(idx)
                    slot = idx
                } else if card.isPilot {
                    for (idx, lu) in uniqueLinkUnits.enumerated() where lu.matchesLink(with: card) {
                        mask |= (1 << UInt64(idx))
                    }
                }

                var tMask: UInt64 = 0
                for t in card.traits {
                    if let bit = traitBitByName[t] { tMask |= bit }
                }
                var reqMask: UInt64 = 0
                if let needed = context.requiredTraitsByCardCode[card.code] {
                    for t in needed {
                        if let bit = traitBitByName[t] { reqMask |= bit }
                    }
                }

                let isMVP = context.mvpCardStats[card.code] != nil && card.level <= 5
                map[card.code] = FastCard(
                    codeID: nextCodeID,
                    level: UInt8(clamping: max(0, card.level)),
                    cost: UInt8(clamping: max(0, card.cost)),
                    isUnit: card.isUnit,
                    isPurePilot: card.isPurePilot,
                    isPilot: card.isPilot,
                    isBase: card.isBase,
                    isProactive: card.isProactiveEarlyPlay,
                    isBlocker: card.isUnit && card.isBlocker,
                    isDrawOrRamp: card.isDrawOrRampCommand,
                    hasBurst: card.hasBurst,
                    isMVP: isMVP,
                    linkMask: mask,
                    isLinkUnit: isLU,
                    linkUnitSlot: slot,
                    traitMask: tMask,
                    reqTraitMask: reqMask
                )
                nextCodeID &+= 1
            }
            self.encodedByCode = map
            self.encodedDeck = cards.compactMap { map[$0.code] }
        }

        func encode(_ card: Card) -> FastCard {
            encodedByCode[card.code] ?? FastCard(
                codeID: 0,
                level: UInt8(clamping: max(0, card.level)),
                cost: UInt8(clamping: max(0, card.cost)),
                isUnit: card.isUnit,
                isPurePilot: card.isPurePilot,
                isPilot: card.isPilot,
                isBase: card.isBase,
                isProactive: card.isProactiveEarlyPlay,
                isBlocker: card.isUnit && card.isBlocker,
                isDrawOrRamp: card.isDrawOrRampCommand,
                hasBurst: card.hasBurst,
                isMVP: false,
                linkMask: 0,
                isLinkUnit: false,
                linkUnitSlot: -1,
                traitMask: 0,
                reqTraitMask: 0
            )
        }

        func poolStats(for cards: [FastCard], goingFirst: Bool) -> PoolQuickStats {
            let t1Cap: UInt8 = goingFirst ? 1 : 2
            let t2Cap: UInt8 = goingFirst ? 2 : 3
            var t2U = 0
            var t1P = 0
            var pilotsBySlot = [Int](repeating: 0, count: linkSlotCount)
            for c in cards {
                if c.isProactive && c.level <= t1Cap && c.cost <= t1Cap {
                    t1P += 1
                }
                if c.isUnit && c.level <= t2Cap && c.cost <= t2Cap {
                    t2U += 1
                }
                if c.isPilot && c.linkMask != 0 {
                    var m = c.linkMask
                    while m != 0 {
                        let bit = m.trailingZeroBitCount
                        if bit < linkSlotCount {
                            pilotsBySlot[bit] += 1
                        }
                        m &= (m - 1)
                    }
                }
            }
            return PoolQuickStats(
                poolSize: cards.count,
                t2UnitCount: t2U,
                t1PlayCount: t1P,
                pilotsByLinkSlot: pilotsBySlot
            )
        }

        func subtractingHand(
            _ hand: ArraySlice<FastCard>,
            from totals: PoolQuickStats,
            goingFirst: Bool
        ) -> PoolQuickStats {
            let t1Cap: UInt8 = goingFirst ? 1 : 2
            let t2Cap: UInt8 = goingFirst ? 2 : 3
            var t2U = totals.t2UnitCount
            var t1P = totals.t1PlayCount
            var pilots = totals.pilotsByLinkSlot
            for c in hand {
                if c.isProactive && c.level <= t1Cap && c.cost <= t1Cap {
                    t1P = max(0, t1P - 1)
                }
                if c.isUnit && c.level <= t2Cap && c.cost <= t2Cap {
                    t2U = max(0, t2U - 1)
                }
                if c.isPilot && c.linkMask != 0 {
                    var m = c.linkMask
                    while m != 0 {
                        let bit = m.trailingZeroBitCount
                        if bit < pilots.count {
                            pilots[bit] = max(0, pilots[bit] - 1)
                        }
                        m &= (m - 1)
                    }
                }
            }
            return PoolQuickStats(
                poolSize: max(0, totals.poolSize - hand.count),
                t2UnitCount: t2U,
                t1PlayCount: t1P,
                pilotsByLinkSlot: pilots
            )
        }
    }

    /// Evaluates the exact legal Turn 1–3 curve score under official single-use EX Resource rules.
    /// Going 1st has caps (1, 2, 3). Going 2nd can spend its single EX Resource on Turn 1 (2, 2, 3),
    /// Turn 2 (1, 3, 3), or Turn 3 (1, 2, 4) — never simultaneously on all three turns!
    private static func scoreHandCore(
        hand: ArraySlice<FastCard>,
        poolStats: PoolQuickStats,
        goingFirst: Bool,
        speedProfile: DeckSpeedProfile
    ) -> CoreScoreResult {
        var unitCount = 0
        var purePilotCount = 0
        var baseCount = 0
        var earlyBase = false
        var earlyBlocker = false
        var earlyDrawOrRamp = false
        var highLevelCount = 0
        var burstCount = 0
        var highLevelBurstCount = 0

        let earlyCap: UInt8 = goingFirst ? 3 : 3
        for card in hand {
            if card.isUnit { unitCount += 1 }
            if card.isPurePilot { purePilotCount += 1 }
            if card.isBase {
                baseCount += 1
                if card.level <= earlyCap && card.cost <= earlyCap { earlyBase = true }
            }
            if card.isBlocker && card.level <= earlyCap && card.cost <= earlyCap {
                earlyBlocker = true
            }
            if card.isDrawOrRamp && card.level <= earlyCap && card.cost <= earlyCap {
                earlyDrawOrRamp = true
            }
            if card.level >= 5 { highLevelCount += 1 }
            if card.hasBurst {
                burstCount += 1
                if card.level >= 4 { highLevelBurstCount += 1 }
            }
        }

        // --- 1. Early Curve under Official Single-Use EX Resource ---
        let t1UnitWeight = speedProfile == .fast ? 20 : (speedProfile == .midrange ? 15 : 10)
        let t2UnitWeight = speedProfile == .fast ? 22 : (speedProfile == .midrange ? 24 : 20)
        let t3PlayWeight = speedProfile == .control ? 16 : 12

        let plans: [(exTurn: Int, c1: UInt8, c2: UInt8, c3: UInt8)] = goingFirst
            ? [(0, 1, 2, 3)]
            : [(1, 2, 2, 3), (2, 1, 3, 3), (3, 1, 2, 4)]

        var bestCurvePts = -1
        var bestPlanTurn = 0
        var bestT1U = 0
        var bestT2U = 0
        var bestT3P = 0
        var bestT1P = 0
        var bestT2P = 0

        for plan in plans {
            var t1U = 0, t2U = 0, t3U = 0
            var t1P = 0, t2P = 0, t3P = 0
            for card in hand where card.isProactive {
                if card.level <= plan.c1 && card.cost <= plan.c1 {
                    t1P += 1
                    if card.isUnit { t1U += 1 }
                }
                if card.level <= plan.c2 && card.cost <= plan.c2 {
                    t2P += 1
                    if card.isUnit { t2U += 1 }
                }
                if card.level <= plan.c3 && card.cost <= plan.c3 {
                    t3P += 1
                    if card.isUnit { t3U += 1 }
                }
            }

            var pts = 0
            if t1U > 0 {
                pts += t1UnitWeight
            } else if t1P > 0 {
                pts += max(6, t1UnitWeight - 7)
            }

            if t2U > 0 {
                let distinct = t2U >= 2 || t1U == 0
                pts += distinct ? t2UnitWeight : max(10, t2UnitWeight - 8)
            } else if t2P > 0 {
                pts += max(8, t2UnitWeight - 10)
            }

            if t3P >= 2 || (t3U > 0 && (t1P > 0 || t2P > 0)) {
                pts += t3PlayWeight
            } else if t3P > 0 {
                pts += t3PlayWeight / 2
            }

            if pts > bestCurvePts {
                bestCurvePts = pts
                bestPlanTurn = plan.exTurn
                bestT1U = t1U
                bestT2U = t2U
                bestT3P = t3P
                bestT1P = t1P
                bestT2P = t2P
            }
        }

        var curvePts = max(0, bestCurvePts)
        // Early Base (1 copy Lv≤3 replaces 3HP EX Base + adds 1 Shield to hand on Deploy!)
        if baseCount == 1 && earlyBase {
            curvePts += (speedProfile == .control ? 7 : 5)
        }
        // Early Blocker helps stabilize across archetypes
        if earlyBlocker && bestT2P > 0 {
            curvePts += (speedProfile == .control ? 5 : 3)
        }
        // Early Draw / Filter / Ramp smoothes opening hands
        if earlyDrawOrRamp {
            curvePts += 4
        }
        curvePts = min(46, curvePts)

        // --- 2. Exact Hypergeometric Recovery Odds ---
        let oddsPts: Int
        if bestT2U == 0 && poolStats.poolSize > 0 {
            let pRec = HypergeometricMath.probabilityAtLeast(
                population: poolStats.poolSize,
                successes: poolStats.t2UnitCount,
                draws: min(2, poolStats.poolSize),
                minimum: 1
            )
            oddsPts = Int((pRec * 10.0).rounded())
        } else if bestT1P == 0 && speedProfile == .fast && poolStats.poolSize > 0 {
            let pT1 = HypergeometricMath.probabilityAtLeast(
                population: poolStats.poolSize,
                successes: poolStats.t1PlayCount,
                draws: min(1, poolStats.poolSize),
                minimum: 1
            )
            oddsPts = Int((pT1 * 5.0).rounded())
        } else {
            oddsPts = 6
        }

        // --- 3. Legal Link Timing + Cost & Trait Synergies (0...24 pts) ---
        var bestLinkTurn: Int? = nil
        var bestLinkLevel: Int? = nil
        var matchedUnitCodes: UInt64 = 0

        for i in hand.indices {
            let u = hand[i]
            guard u.isLinkUnit, u.linkMask != 0 else { continue }
            for j in hand.indices where j != i {
                let p = hand[j]
                guard p.isPilot, (u.linkMask & p.linkMask) != 0 else { continue }
                let linkLv = Int(max(u.level, p.level))
                let legalTurn = earliestLegalLinkTurn(unit: u, pilot: p, goingFirst: goingFirst)
                matchedUnitCodes |= u.linkMask
                if bestLinkTurn == nil || legalTurn < (bestLinkTurn ?? 99) {
                    bestLinkTurn = legalTurn
                    bestLinkLevel = linkLv
                }
            }
        }

        var synergyPts = 0
        var bestHalfProb = 0.0
        if let linkTurn = bestLinkTurn {
            synergyPts += linkTurn <= 3 ? 18 : (linkTurn <= 4 ? 14 : 9)
        } else if poolStats.poolSize > 0 {
            for card in hand where card.isLinkUnit && (card.linkMask & matchedUnitCodes) == 0 {
                let slot = card.linkUnitSlot
                guard slot >= 0 && slot < poolStats.pilotsByLinkSlot.count else { continue }
                let unseenPilots = poolStats.pilotsByLinkSlot[slot]
                guard unseenPilots > 0 else { continue }
                let drawsByLink = max(1, min(poolStats.poolSize, goingFirst ? Int(card.level) : max(1, Int(card.level) - 1)))
                let prob = HypergeometricMath.probabilityAtLeast(
                    population: poolStats.poolSize,
                    successes: unseenPilots,
                    draws: drawsByLink,
                    minimum: 1
                )
                if prob > bestHalfProb {
                    bestHalfProb = prob
                }
            }
            if bestHalfProb >= 0.35 {
                synergyPts += Int((bestHalfProb * 6.0).rounded())
            }
        }

        // Trait payoff + enabler synergy (excludes same cardCode)
        var traitHits = 0
        for i in hand.indices {
            let c = hand[i]
            guard c.reqTraitMask != 0 else { continue }
            var matched = false
            for j in hand.indices where j != i {
                if hand[j].codeID != c.codeID && (hand[j].traitMask & c.reqTraitMask) != 0 {
                    matched = true
                    break
                }
            }
            if matched { traitHits += 1 }
        }
        if traitHits > 0 {
            synergyPts += min(5, traitHits * 3)
        }
        synergyPts = min(24, synergyPts)

        // --- 4. Hand Structure & Brick Checks ---
        var structurePts = 8
        if unitCount == 0 {
            structurePts -= 16
        } else if unitCount >= 2 && unitCount <= 4 {
            structurePts += 6
        }
        if purePilotCount >= 3 {
            structurePts -= 14
        } else if purePilotCount >= 2 && unitCount == 0 {
            structurePts -= 8
        }
        if baseCount >= 2 {
            structurePts -= 10
        }
        if highLevelCount >= 3 {
            structurePts -= (speedProfile == .control ? 8 : 14)
        }
        let burstOverload = burstCount >= 3 && highLevelBurstCount >= 2
        if burstOverload {
            structurePts -= 6
        }
        if bestT3P == 0 {
            structurePts -= 16
        }

        // --- 5. Statistically Gated MVP Bonus (0...6 pts) ---
        var mvpPts = 0
        var seenMVP1: UInt16 = 0
        var seenMVP2: UInt16 = 0
        for card in hand where card.isMVP {
            if card.codeID != seenMVP1 && card.codeID != seenMVP2 {
                if seenMVP1 == 0 {
                    seenMVP1 = card.codeID
                    mvpPts += 4
                } else {
                    seenMVP2 = card.codeID
                    mvpPts += 2
                    break
                }
            }
        }

        let total = max(0, min(100, curvePts + oddsPts + synergyPts + structurePts + mvpPts))
        return CoreScoreResult(
            total: total,
            curvePts: curvePts,
            oddsPts: oddsPts,
            synergyPts: synergyPts,
            structurePts: structurePts,
            mvpPts: mvpPts,
            bestEXPlanTurn: bestPlanTurn,
            bestLinkTurn: bestLinkTurn,
            bestLinkLevel: bestLinkLevel,
            bestHalfLinkProb: bestHalfProb,
            traitHitCount: traitHits,
            t1UnitCount: bestT1U,
            t2UnitCount: bestT2U,
            t3PlayCount: bestT3P,
            t1PlayCount: bestT1P,
            t2PlayCount: bestT2P,
            hasEarlyBase: baseCount == 1 && earlyBase,
            hasEarlyBlocker: earlyBlocker,
            hasEarlyDrawOrRamp: earlyDrawOrRamp,
            burstOverload: burstOverload
        )
    }

    /// Computes the earliest legal turn `1...7` a Unit + Pilot pair can Link,
    /// accounting for BOTH Level and Cost (same-turn deploy+pair OR staggered deploy on t-1 + pair on t)
    /// under single-use EX Resource rules.
    private static func earliestLegalLinkTurn(unit: FastCard, pilot: FastCard, goingFirst: Bool) -> Int {
        let uLv = Int(unit.level)
        let uCost = Int(unit.cost)
        let pLv = Int(pilot.level)
        let pCost = Int(pilot.cost)

        for t in 1...7 {
            let effNoEX = t
            let effWithEX = goingFirst ? t : (t + 1)

            // Same-turn deploy + pair (using EX on turn t if Going 2nd)
            if uLv <= effWithEX && pLv <= effWithEX && (uCost + pCost) <= effWithEX {
                return t
            }
            // Staggered deploy: Unit deployed on t-1, Pilot paired on t
            if t >= 2 {
                // Option A: Unit on t-1 without EX (cap t-1), Pilot on t with EX (cap effWithEX)
                if uLv <= (t - 1) && uCost <= (t - 1) && pLv <= effWithEX && pCost <= effWithEX {
                    return t
                }
                // Option B (Going 2nd): Unit on t-1 WITH EX (cap t), Pilot on t without EX (cap t)
                if !goingFirst && uLv <= t && uCost <= t && pLv <= effNoEX && pCost <= effNoEX {
                    return t
                }
            }
        }
        return 7
    }

    // MARK: - Human-Readable Explanation Builder (Reads Directly From `CoreScoreResult`)

    private struct DetailedExplanation {
        let reasons: [HandAdviceReason]
        let breakdown: [HandFactorBreakdown]
        let mvpHits: [String]
    }

    private static func buildDetailedExplanation(
        hand: [Card],
        unseenPool: [Card],
        goingFirst: Bool,
        context: HandAdvisorContext,
        core: CoreScoreResult
    ) -> DetailedExplanation {
        var reasons: [HandAdviceReason] = []
        var breakdown: [HandFactorBreakdown] = []

        let profile = context.speedProfile
        let units = hand.filter(\.isUnit)
        let purePilots = hand.filter(\.isPurePilot)
        let allPilots = hand.filter(\.isPilot)
        let bases = hand.filter(\.isBase)
        let highLevelCount = hand.filter { $0.level >= 5 }.count

        let t1Cap = (goingFirst || core.bestEXPlanTurn != 1) ? 1 : 2
        let t2Cap = (goingFirst || core.bestEXPlanTurn != 2) ? 2 : 3

        let t1UnitCards = units.filter { $0.level <= t1Cap && $0.cost <= t1Cap }
        let t2UnitCards = units.filter { $0.level <= t2Cap && $0.cost <= t2Cap }
        let t1PlayCards = hand.filter { $0.isProactiveEarlyPlay && $0.level <= t1Cap && $0.cost <= t1Cap }
        let t2PlayCards = hand.filter { $0.isProactiveEarlyPlay && $0.level <= t2Cap && $0.cost <= t2Cap }

        if let u1 = t1UnitCards.first {
            if goingFirst {
                reasons.append(HandAdviceReason(id: "t1-unit", text: String(localized: "Turn 1 Unit ready (\(u1.name))"), tone: .positive, sourceTab: String(localized: "Tempo")))
            } else {
                reasons.append(HandAdviceReason(id: "t1-unit-ex", text: String(localized: "Turn 1 Unit with EX (\(u1.name))"), tone: .positive, sourceTab: String(localized: "Tempo")))
            }
        } else if let p1 = t1PlayCards.first {
            reasons.append(HandAdviceReason(id: "t1-play", text: String(localized: "Turn 1 play available (\(p1.name))"), tone: .positive, sourceTab: String(localized: "Tempo")))
        }

        if let u2 = t2UnitCards.first, t1UnitCards.isEmpty {
            reasons.append(HandAdviceReason(id: "t2-unit", text: String(localized: "Turn 2 Unit ready (\(u2.name))"), tone: .positive, sourceTab: String(localized: "Tempo")))
        } else if let p2 = t2PlayCards.first, t1PlayCards.isEmpty {
            reasons.append(HandAdviceReason(id: "t2-play", text: String(localized: "Turn 2 play ready (\(p2.name))"), tone: .positive, sourceTab: String(localized: "Tempo")))
        }

        if core.hasEarlyBase, let base = bases.first {
            reasons.append(HandAdviceReason(id: "early-base", text: String(localized: "Early Base (\(base.name)) upgrades EX Base & adds 1 Shield"), tone: .positive, sourceTab: String(localized: "Overview")))
        }

        let unseenCount = unseenPool.count
        let missingEarlySummary: String
        if core.t2UnitCount == 0 && unseenCount > 0 {
            let recCap = goingFirst ? 2 : 3
            let unseenT2Units = unseenPool.filter { $0.isUnit && $0.level <= recCap && $0.cost <= recCap }.count
            let pRecover = HypergeometricMath.probabilityAtLeast(
                population: unseenCount,
                successes: unseenT2Units,
                draws: min(2, unseenCount),
                minimum: 1
            )
            let pStr = pct(pRecover)
            missingEarlySummary = String(localized: "No Turn 2 Unit yet — \(pStr) to draw 1 of \(unseenT2Units) left by Turn 2.")
            if core.t2PlayCount == 0 {
                reasons.append(HandAdviceReason(
                    id: "no-t2-play",
                    text: String(localized: "No Turn 1–2 play (\(pStr) to draw a T2 Unit)"),
                    tone: .warning,
                    sourceTab: String(localized: "Odds")
                ))
            } else {
                reasons.append(HandAdviceReason(
                    id: "no-t2-unit",
                    text: String(localized: "No early Unit yet (\(pStr) to draw by Turn 2)"),
                    tone: .warning,
                    sourceTab: String(localized: "Odds")
                ))
            }
        } else {
            missingEarlySummary = String(localized: "Early curve covered (\(core.t1PlayCount) T1, \(core.t2PlayCount) T2, \(core.t3PlayCount) T3 plays).")
        }

        let exPlanLabel = goingFirst
            ? String(localized: "Going 1st (T1 Lv.1, T2 Lv.2, T3 Lv.3)")
            : String(localized: "Going 2nd (EX spent on Turn \(max(1, core.bestEXPlanTurn)))")

        breakdown.append(
            HandFactorBreakdown(
                id: "curve",
                category: String(localized: "Early Curve (\(profile.localizedName))"),
                sourceTab: String(localized: "Overview + Odds"),
                summary: String(localized: "\(core.t1UnitCount) T1 Unit · \(core.t2UnitCount) T2 Unit · \(core.t3PlayCount) T3 plays"),
                detail: "\(exPlanLabel). \(missingEarlySummary)",
                impactPoints: core.curvePts + core.oddsPts
            )
        )

        // Links & Traits breakdown
        var synergyDetails: [String] = []
        for unit in units where unit.hasLinkRequirements {
            for pilot in allPilots where unit.matchesLink(with: pilot) {
                let linkLv = max(unit.level, pilot.level)
                synergyDetails.append("Link: \(unit.name) + \(pilot.pilotName ?? pilot.name) (Lv.\(linkLv), C\(unit.cost)+\(pilot.cost))")
            }
        }
        if let linkTurn = core.bestLinkTurn, let linkLv = core.bestLinkLevel {
            reasons.append(HandAdviceReason(
                id: "link-complete",
                text: String(localized: "Link Pair in hand — legal by Turn \(linkTurn) (Lv.\(linkLv))"),
                tone: .positive,
                sourceTab: String(localized: "Synergies")
            ))
        } else if core.bestHalfLinkProb >= 0.35 {
            let pHalf = pct(core.bestHalfLinkProb)
            synergyDetails.append(String(localized: "Half-Link in hand (\(pHalf) to draw matching Pilot on curve)"))
        }
        if core.traitHitCount > 0 {
            synergyDetails.append(String(localized: "\(core.traitHitCount) Trait synergy active in hand"))
        }

        if !synergyDetails.isEmpty || context.analytics.linkSynergy.totalLinkPairCount > 0 {
            breakdown.append(
                HandFactorBreakdown(
                    id: "synergy",
                    category: String(localized: "Links & Trait Support"),
                    sourceTab: String(localized: "Synergies"),
                    summary: core.bestLinkTurn.map { String(localized: "Link online Turn \($0)") } ?? (synergyDetails.isEmpty ? String(localized: "No active combo yet") : String(localized: "Partial synergy")),
                    detail: synergyDetails.isEmpty ? String(localized: "No Link Pair or trait combo assembled in opening 5.") : synergyDetails.joined(separator: " · "),
                    impactPoints: core.synergyPts
                )
            )
        }

        // Hand Balance breakdown
        var structureNotes: [String] = []
        if units.isEmpty {
            structureNotes.append(String(localized: "0 Units in opening 5"))
            reasons.append(HandAdviceReason(id: "zero-units", text: String(localized: "No Units in hand — hard to contest board"), tone: .warning, sourceTab: String(localized: "Overview")))
        } else if units.count >= 2 && units.count <= 4 {
            structureNotes.append(String(localized: "Healthy Unit count (\(units.count))"))
        }
        if purePilots.count >= 3 {
            structureNotes.append(String(localized: "Pilot flood (\(purePilots.count) pure Pilots)"))
            reasons.append(HandAdviceReason(id: "pilot-flood", text: String(localized: "Clunky hand: \(purePilots.count) Pilots need Units first"), tone: .warning, sourceTab: String(localized: "Overview")))
        } else if purePilots.count >= 2 && units.isEmpty {
            structureNotes.append(String(localized: "\(purePilots.count) Pilots stranded with 0 Units"))
        }
        if bases.count >= 2 {
            structureNotes.append(String(localized: "\(bases.count) Bases clog opening hand"))
            reasons.append(HandAdviceReason(id: "base-flood", text: String(localized: "\(bases.count) Bases in opening 5 slow your start"), tone: .warning, sourceTab: String(localized: "Overview")))
        }
        if highLevelCount >= 3 {
            structureNotes.append(String(localized: "\(highLevelCount) late-game cards (Lv.5+)"))
            reasons.append(HandAdviceReason(id: "top-heavy", text: String(localized: "Top-heavy: \(highLevelCount) cards at Lv.5+ sit idle early"), tone: .warning, sourceTab: String(localized: "Overview")))
        }
        if core.burstOverload {
            structureNotes.append(String(localized: "Heavy Burst cards stuck in hand instead of Shields"))
            reasons.append(HandAdviceReason(id: "burst-overload", text: String(localized: "3+ Burst cards in hand — weakens your 6 Shields"), tone: .warning, sourceTab: String(localized: "Synergies")))
        }
        if core.t3PlayCount == 0 {
            structureNotes.append(String(localized: "0 plays by Turn 3 (severe brick)"))
            reasons.append(HandAdviceReason(id: "t3-brick", text: String(localized: "Severe brick: nothing playable in Turns 1–3"), tone: .warning, sourceTab: String(localized: "Tempo")))
        }

        let balanceSummary = String(localized: "\(units.count) Units · \(allPilots.count) Pilots · \(bases.count) Bases")
            + (highLevelCount > 0 ? " · \(highLevelCount) Lv.5+" : "")
        breakdown.append(
            HandFactorBreakdown(
                id: "structure",
                category: String(localized: "Hand Balance"),
                sourceTab: String(localized: "Overview"),
                summary: balanceSummary,
                detail: structureNotes.isEmpty ? String(localized: "Clean, balanced card mix for your opening turns.") : structureNotes.joined(separator: " · "),
                impactPoints: core.structurePts
            )
        )

        // MVP hits
        var mvpHits: [String] = []
        var seenMVP: Set<String> = []
        for card in hand where !seenMVP.contains(card.code) {
            if let stat = context.mvpCardStats[card.code], card.level <= 5 {
                seenMVP.insert(card.code)
                let wrStr = pct(stat.winRate)
                mvpHits.append(String(localized: "\(card.name) (\(wrStr) in \(stat.total) games)"))
            }
        }
        if let firstMVP = mvpHits.first {
            reasons.append(HandAdviceReason(
                id: "mvp-hit",
                text: String(localized: "Includes proven deck MVP: \(firstMVP)"),
                tone: .positive,
                sourceTab: String(localized: "Matches")
            ))
        }

        let orderedReasons = reasons.sorted { lhs, rhs in
            if core.total < 55 {
                if lhs.tone != rhs.tone { return lhs.tone == .warning }
            } else {
                if lhs.tone != rhs.tone { return lhs.tone == .positive }
            }
            return false
        }

        return DetailedExplanation(
            reasons: orderedReasons,
            breakdown: breakdown,
            mvpHits: mvpHits
        )
    }

    private static func deterministicSeed(hand: [Card], unseen: [Card], goingFirst: Bool) -> UInt64 {
        var h: UInt64 = goingFirst ? 0x9E37_79B9_7F4A_7C15 : 0xBF58_476D_1CE4_E5B9
        for code in hand.map(\.code).sorted() {
            for byte in code.utf8 {
                h = (h ^ UInt64(byte)) &* 0x1000_0000_01B3
            }
            h ^= 0xFF
        }
        for code in unseen.map(\.code) {
            for byte in code.utf8 {
                h = (h ^ UInt64(byte)) &* 0x1000_0000_01B3
            }
        }
        return h == 0 ? 0xDEAD_BEEF_CAFE_BABE : h
    }

    private static func pct(_ value: Double) -> String {
        "\(Int((value * 100.0).rounded()))%"
    }

    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
