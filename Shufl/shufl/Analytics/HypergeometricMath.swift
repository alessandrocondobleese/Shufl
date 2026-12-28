import Foundation

nonisolated struct TurnProbability: Hashable, Sendable, Identifiable {
    let turn: Int
    let effectiveLevel: Int
    let cardsSeen: Int
    let probability: Double
    let label: String

    var id: Int { turn }
}

nonisolated struct ShieldBurstOdds: Hashable, Sendable {
    let burstCount: Int
    let deckSize: Int
    let expectedInSixShields: Double
    let atLeastOne: Double
    let atLeastTwo: Double
    let atLeastThree: Double
}

nonisolated enum HypergeometricMath {
    static let openingHandSize = 5
    static let shieldCount = 6

    /// Log binomial coefficient ln(C(n, k)) using lgamma for overflow-safe precision.
    static func logChoose(_ n: Int, _ k: Int) -> Double {
        if k < 0 || k > n { return -.infinity }
        if k == 0 || k == n { return 0.0 }
        return lgamma(Double(n + 1)) - lgamma(Double(k + 1)) - lgamma(Double(n - k + 1))
    }

    /// Exact hypergeometric PMF: P(X = k) drawing `draws` from `population` containing `successes`.
    static func pmf(population N: Int, successes K: Int, draws n: Int, exact k: Int) -> Double {
        guard N > 0, K >= 0, K <= N, n >= 0, n <= N else { return 0 }
        let minK = max(0, n - (N - K))
        let maxK = min(n, K)
        guard k >= minK && k <= maxK else { return 0 }
        let logProb = logChoose(K, k) + logChoose(N - K, n - k) - logChoose(N, n)
        return max(0, min(1, exp(logProb)))
    }

    /// P(X >= minSuccesses)
    static func probabilityAtLeast(
        population N: Int,
        successes K: Int,
        draws n: Int,
        minimum minSuccesses: Int = 1
    ) -> Double {
        guard N > 0 else { return 0 }
        if minSuccesses <= 0 { return 1 }
        let clampedK = max(0, min(K, N))
        let clampedN = max(0, min(n, N))
        if minSuccesses > clampedK || minSuccesses > clampedN { return 0 }

        var total = 0.0
        let upper = min(clampedK, clampedN)
        for k in minSuccesses...upper {
            total += pmf(population: N, successes: clampedK, draws: clampedN, exact: k)
        }
        return max(0, min(1, total))
    }

    /// P(X = 0)
    static func probabilityZero(population N: Int, successes K: Int, draws n: Int) -> Double {
        guard N > 0 else { return 1 }
        let clampedK = max(0, min(K, N))
        let clampedN = max(0, min(n, N))
        return pmf(population: N, successes: clampedK, draws: clampedN, exact: 0)
    }

    /// Official Gundam TCG opening-hand probability with 1 bottom-5 mulligan:
    /// Return opening 5 to the bottom, draw 5 fresh cards from the remaining `N - 5` cards without replacement,
    /// then shuffle the deck. Falls back to independent redraw only if `N < 2 * handSize`.
    static func probabilityWithMulligan(
        population N: Int,
        successes K: Int,
        handSize: Int = openingHandSize,
        minimum minSuccesses: Int = 1
    ) -> Double {
        guard N > 0 else { return 0 }
        if minSuccesses <= 0 { return 1 }
        let clampedK = max(0, min(K, N))
        let h = max(0, min(handSize, N))
        if minSuccesses > clampedK || minSuccesses > h { return 0 }

        guard N >= 2 * h else {
            let singleAttempt = probabilityAtLeast(
                population: N,
                successes: clampedK,
                draws: h,
                minimum: minSuccesses
            )
            return max(0, min(1, 1.0 - pow(1.0 - singleAttempt, 2)))
        }

        var failBoth = 0.0
        let remainingN = N - h
        for x in 0..<minSuccesses {
            let pFirst = pmf(population: N, successes: clampedK, draws: h, exact: x)
            guard pFirst > 0 else { continue }
            let remainingK = clampedK - x
            let pSecondFail = 1.0 - probabilityAtLeast(
                population: remainingN,
                successes: remainingK,
                draws: h,
                minimum: minSuccesses
            )
            failBoth += pFirst * pSecondFail
        }
        return max(0, min(1, 1.0 - failBoth))
    }

    /// Probability that ALL `copies` of a card are trapped inside the 6 face-down Shields (prize risk).
    static func probabilityAllInShields(population N: Int, copies K: Int) -> Double {
        guard N > 0, K > 0, K <= shieldCount, K <= N else { return 0 }
        let draws = min(shieldCount, N)
        return pmf(population: N, successes: K, draws: draws, exact: K)
    }

    /// Exact Gundam TCG cards seen upon reaching effective Level `level`:
    /// - Going 1st draws on Turn 1 → reaches Level L on Turn L with `5 + L` cards seen (1 card ahead).
    /// - Going 2nd starts with 1 EX Resource (already Level 1 on Opp T1 with 5 cards) → reaches Level L with `4 + L` cards seen.
    static func cardsSeenForLevel(_ level: Int, goingFirst: Bool, population N: Int) -> Int {
        let clampedLevel = max(1, level)
        let raw = goingFirst ? (openingHandSize + clampedLevel) : (openingHandSize - 1 + clampedLevel)
        return min(max(openingHandSize, raw), max(N, 1))
    }

    /// Probability of hitting at least `minSuccesses` by the turn you reach each Level `1...maxLevel`.
    /// Directly captures the real Gundam TCG Going 1st (`5 + L` cards) vs Going 2nd (`4 + L` cards) draw tradeoff.
    static func levelByLevelCurve(
        population N: Int,
        successes K: Int,
        goingFirst: Bool,
        minimum minSuccesses: Int = 1,
        maxLevel: Int = 6,
        includeMulligan: Bool = false
    ) -> [TurnProbability] {
        guard N > 0, maxLevel >= 1 else { return [] }
        return (1...maxLevel).map { level in
            let seen = cardsSeenForLevel(level, goingFirst: goingFirst, population: N)
            let extraDraws = max(0, seen - openingHandSize)
            let prob: Double
            if includeMulligan {
                prob = probabilityByDrawsWithMulligan(
                    population: N,
                    successes: K,
                    extraDrawsAfterOpening: extraDraws,
                    minimum: minSuccesses
                )
            } else {
                prob = probabilityAtLeast(
                    population: N,
                    successes: K,
                    draws: seen,
                    minimum: minSuccesses
                )
            }
            let turnLabel = goingFirst ? "T\(level)·L\(level)" : (level == 1 ? String(localized: "OppT1·L1") : "T\(level - 1)·L\(level)")
            return TurnProbability(
                turn: level,
                effectiveLevel: level,
                cardsSeen: seen,
                probability: prob,
                label: turnLabel
            )
        }
    }

    /// Exact probability of holding `>= minSuccesses` after opening 5 (mulliganing on miss) + `extraDrawsAfterOpening` subsequent draws.
    static func probabilityByDrawsWithMulligan(
        population N: Int,
        successes K: Int,
        extraDrawsAfterOpening extra: Int,
        handSize: Int = openingHandSize,
        minimum minSuccesses: Int = 1
    ) -> Double {
        guard N > 0 else { return 0 }
        if minSuccesses <= 0 { return 1 }
        let clampedK = max(0, min(K, N))
        let h = max(0, min(handSize, N))
        let e = max(0, min(extra, N - h))
        if e == 0 {
            return probabilityWithMulligan(population: N, successes: clampedK, handSize: h, minimum: minSuccesses)
        }
        guard N >= 2 * h else {
            return probabilityAtLeast(population: N, successes: clampedK, draws: h + e, minimum: minSuccesses)
        }

        // If first hand hits >= minSuccesses, we keep and already succeed.
        // If first hand has x1 < minSuccesses, we bottom those h cards, draw h fresh (x2) from N-h,
        // THEN shuffle the remaining N-h cards (containing K - x2 successes!) and draw e more cards.
        var failTotal = 0.0
        for x1 in 0..<minSuccesses {
            let p1 = pmf(population: N, successes: clampedK, draws: h, exact: x1)
            guard p1 > 0 else { continue }
            for x2 in 0..<minSuccesses {
                let p2 = pmf(population: N - h, successes: clampedK - x1, draws: h, exact: x2)
                guard p2 > 0 else { continue }
                let neededAfterMull = minSuccesses - x2
                let pExtraFail = 1.0 - probabilityAtLeast(
                    population: N - h,
                    successes: clampedK - x2,
                    draws: e,
                    minimum: neededAfterMull
                )
                failTotal += p1 * p2 * pExtraFail
            }
        }
        return max(0, min(1, 1.0 - failTotal))
    }

    /// Official Gundam TCG turn-by-turn cumulative probability curve:
    /// Both players open with 5 cards and draw 1 on Turn 1 (`5 + turn` cards on their own Turn `t`).
    static func turnByTurnCurve(
        population N: Int,
        successes K: Int,
        goingFirst: Bool,
        minimum minSuccesses: Int = 1,
        maxTurn: Int = 6,
        includeMulligan: Bool = false
    ) -> [TurnProbability] {
        guard N > 0, maxTurn >= 0 else { return [] }
        return (0...maxTurn).map { turn in
            let seen = min(openingHandSize + turn, N)
            let effectiveLevel = goingFirst ? turn : (turn + 1)
            let label: String
            if turn == 0 {
                label = String(localized: "Open 5")
            } else {
                label = "T\(turn)·L\(effectiveLevel)"
            }
            let prob: Double
            if includeMulligan {
                prob = probabilityByDrawsWithMulligan(
                    population: N,
                    successes: K,
                    extraDrawsAfterOpening: turn,
                    minimum: minSuccesses
                )
            } else {
                prob = probabilityAtLeast(
                    population: N,
                    successes: K,
                    draws: seen,
                    minimum: minSuccesses
                )
            }
            return TurnProbability(
                turn: turn,
                effectiveLevel: effectiveLevel,
                cardsSeen: seen,
                probability: prob,
                label: label
            )
        }
    }

    /// Joint probability P(at least 1 from group A AND at least 1 from group B) in `draws` cards.
    /// Uses exact inclusion-exclusion accounting for any `overlap` cards belonging to both groups.
    static func comboProbability(
        population N: Int,
        groupA: Int,
        groupB: Int,
        overlap: Int = 0,
        draws n: Int
    ) -> Double {
        guard N > 0, groupA > 0, groupB > 0 else { return 0 }
        let clampedN = max(0, min(n, N))
        let unionSize = min(N, max(0, groupA + groupB - overlap))
        let pNoA = probabilityZero(population: N, successes: groupA, draws: clampedN)
        let pNoB = probabilityZero(population: N, successes: groupB, draws: clampedN)
        let pNeither = probabilityZero(population: N, successes: unionSize, draws: clampedN)
        return max(0, min(1, 1.0 - pNoA - pNoB + pNeither))
    }

    /// Joint combo probability with 1 official Gundam TCG bottom-5 mulligan (draw 5 from remaining N-5 without replacement).
    static func comboProbabilityWithMulligan(
        population N: Int,
        groupA: Int,
        groupB: Int,
        overlap: Int = 0,
        handSize: Int = openingHandSize
    ) -> Double {
        guard N > 0, groupA > 0, groupB > 0 else { return 0 }
        let h = max(0, min(handSize, N))
        guard N >= 2 * h else {
            let single = comboProbability(population: N, groupA: groupA, groupB: groupB, overlap: overlap, draws: h)
            return max(0, min(1, 1.0 - pow(1.0 - single, 2)))
        }

        let ov = max(0, min(overlap, min(groupA, groupB)))
        let aOnly = max(0, groupA - ov)
        let bOnly = max(0, groupB - ov)
        let rest = max(0, N - aOnly - bOnly - ov)
        let logDenom = logChoose(N, h)

        var failBoth = 0.0
        // Failing opening hand has 0 overlap cards AND either (a = 0, b in 0...h) or (b = 0, a in 1...h)
        // Case 1: a = 0, b in 0...min(h, bOnly)
        for b in 0...min(h, bOnly) {
            let r = h - b
            guard r >= 0 && r <= rest else { continue }
            let p1 = exp(logChoose(bOnly, b) + logChoose(rest, r) - logDenom)
            let p2Fail = 1.0 - comboProbability(
                population: N - h,
                groupA: groupA,
                groupB: groupB - b,
                overlap: ov,
                draws: h
            )
            failBoth += p1 * p2Fail
        }
        // Case 2: b = 0, a in 1...min(h, aOnly)
        if aOnly >= 1 {
            for a in 1...min(h, aOnly) {
                let r = h - a
                guard r >= 0 && r <= rest else { continue }
                let p1 = exp(logChoose(aOnly, a) + logChoose(rest, r) - logDenom)
                let p2Fail = 1.0 - comboProbability(
                    population: N - h,
                    groupA: groupA - a,
                    groupB: groupB,
                    overlap: ov,
                    draws: h
                )
                failBoth += p1 * p2Fail
            }
        }
        return max(0, min(1, 1.0 - failBoth))
    }

    /// Exact Burst distribution across the 6 face-down Shields set from the Main Deck.
    static func shieldBurstOdds(population N: Int, burstCount K: Int) -> ShieldBurstOdds {
        guard N > 0 else {
            return ShieldBurstOdds(
                burstCount: 0,
                deckSize: 0,
                expectedInSixShields: 0,
                atLeastOne: 0,
                atLeastTwo: 0,
                atLeastThree: 0
            )
        }
        let draws = min(shieldCount, N)
        let expected = Double(draws * min(K, N)) / Double(N)
        return ShieldBurstOdds(
            burstCount: K,
            deckSize: N,
            expectedInSixShields: expected,
            atLeastOne: probabilityAtLeast(population: N, successes: K, draws: draws, minimum: 1),
            atLeastTwo: probabilityAtLeast(population: N, successes: K, draws: draws, minimum: 2),
            atLeastThree: probabilityAtLeast(population: N, successes: K, draws: draws, minimum: 3)
        )
    }
}
