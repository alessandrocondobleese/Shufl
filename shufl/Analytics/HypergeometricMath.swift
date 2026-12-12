import Foundation

nonisolated struct TurnProbability: Hashable, Sendable, Identifiable {
    let turn: Int
    let cardsSeen: Int
    let probability: Double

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

    /// Opening hand probability with 1 official full-hand mulligan (return 5, draw 5 fresh).
    static func probabilityWithMulligan(
        population N: Int,
        successes K: Int,
        handSize: Int = openingHandSize,
        minimum minSuccesses: Int = 1
    ) -> Double {
        let singleAttempt = probabilityAtLeast(
            population: N,
            successes: K,
            draws: handSize,
            minimum: minSuccesses
        )
        return max(0, min(1, 1.0 - pow(1.0 - singleAttempt, 2)))
    }

    /// Turn-by-turn cumulative probability of seeing at least `minSuccesses` copies by Turn 1...maxTurn.
    /// In Gundam TCG both players start with 5 cards and draw 1 each turn (Turn 1 draws 1 → 6 cards seen; Going 2nd starts with EX Resource and draws 1 on Turn 1 as well, or toggleable).
    static func turnByTurnCurve(
        population N: Int,
        successes K: Int,
        goingFirst: Bool,
        minimum minSuccesses: Int = 1,
        maxTurn: Int = 6
    ) -> [TurnProbability] {
        guard N > 0, maxTurn >= 0 else { return [] }
        // Turn 0 = opening hand (5 cards). Turn t >= 1 = 5 + t cards seen (draw 1 at start of each turn).
        // Going 2nd players often evaluate having seen 1 fewer draw before opponent's turn; we model standard draw-per-turn (5 + turn) and allow Going 1st/2nd offset comparison.
        let extraDrawOffset = goingFirst ? 0 : 1
        return (0...maxTurn).map { turn in
            let seen = turn == 0
                ? min(openingHandSize, N)
                : min(openingHandSize + turn + extraDrawOffset, N)
            let prob = probabilityAtLeast(
                population: N,
                successes: K,
                draws: seen,
                minimum: minSuccesses
            )
            return TurnProbability(turn: turn, cardsSeen: seen, probability: prob)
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

    /// Joint combo probability with 1 official full-hand mulligan.
    static func comboProbabilityWithMulligan(
        population N: Int,
        groupA: Int,
        groupB: Int,
        overlap: Int = 0,
        handSize: Int = openingHandSize
    ) -> Double {
        let single = comboProbability(
            population: N,
            groupA: groupA,
            groupB: groupB,
            overlap: overlap,
            draws: handSize
        )
        return max(0, min(1, 1.0 - pow(1.0 - single, 2)))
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
