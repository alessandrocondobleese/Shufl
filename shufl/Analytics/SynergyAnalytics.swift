import Foundation

nonisolated struct TraitEnablerRow: Hashable, Sendable, Identifiable {
    let payoffCard: Card
    let payoffCopies: Int
    let requiredTrait: String
    let enablerCopies: Int
    let deckSize: Int
    let openingEnablerOdds: Double
    let turnTwoEnablerOdds: Double

    var id: String { "\(payoffCard.code)|\(requiredTrait)" }

    var enablerRatio: Double {
        guard deckSize > 0 else { return 0 }
        return Double(enablerCopies) / Double(deckSize)
    }

    var isUnderSupported: Bool {
        enablerCopies < 8
    }
}

nonisolated struct BurstTypeBreakdown: Hashable, Sendable, Identifiable {
    let type: CardType
    let count: Int
    let shareOfBursts: Double
    let atLeastOneInSixShields: Double

    var id: CardType { type }
}

nonisolated struct LevelCombatComparison: Hashable, Sendable, Identifiable {
    let level: Int
    let deckUnitCopies: Int
    let deckAverageAP: Double
    let deckAverageHP: Double
    let deckStatTotal: Double
    let deckEfficiencyPerCost: Double
    let formatAverageAP: Double
    let formatAverageHP: Double
    let formatStatTotal: Double
    let formatEfficiencyPerCost: Double

    var id: Int { level }

    var statTotalDelta: Double { deckStatTotal - formatStatTotal }
    var efficiencyDelta: Double { deckEfficiencyPerCost - formatEfficiencyPerCost }
}

nonisolated struct AdvancedSynergyReport: Hashable, Sendable {
    let traitEnablers: [TraitEnablerRow]
    let underSupportedTraitPayoffs: [TraitEnablerRow]
    let burstByType: [BurstTypeBreakdown]
    let combatByLevel: [LevelCombatComparison]
    let deckOverallEfficiency: Double
    let formatOverallEfficiency: Double
}

nonisolated enum SynergyAnalytics {
    static func analyze(
        entries: [ResolvedDeckEntry],
        baseline: FormatCombatBaseline
    ) -> AdvancedSynergyReport {
        let mainEntries = entries.filter { $0.section == .main }

        // Consolidate quantities by card code
        var cardByCode: [String: Card] = [:]
        var qtyByCode: [String: Int] = [:]
        for entry in mainEntries {
            cardByCode[entry.card.code] = entry.card
            qtyByCode[entry.card.code, default: 0] += entry.quantity
        }
        let consolidated: [CardCount] = qtyByCode.compactMap { code, qty in
            guard qty > 0, let card = cardByCode[code] else { return nil }
            return CardCount(card: card, count: qty)
        }
        let deckSize = consolidated.reduce(0) { $0 + $1.count }
        let safeN = max(deckSize, 1)

        // 1. Trait Enabler Analysis
        var copiesByTrait: [String: Int] = [:]
        for item in consolidated {
            for trait in item.card.traits {
                copiesByTrait[trait, default: 0] += item.count
            }
        }

        var traitRows: [TraitEnablerRow] = []
        for item in consolidated where !item.card.referencedTraits.isEmpty {
            for reqTrait in item.card.referencedTraits {
                let totalWithTrait = copiesByTrait[reqTrait] ?? 0
                // Exclude the payoff card's own copies if it also carries the trait, so we measure true support copies
                let selfCopies = item.card.traits.contains(reqTrait) ? item.count : 0
                let enablers = max(0, totalWithTrait - selfCopies)
                let openOdds = HypergeometricMath.probabilityAtLeast(
                    population: safeN,
                    successes: enablers,
                    draws: min(5, safeN),
                    minimum: 1
                )
                let t2Odds = HypergeometricMath.probabilityAtLeast(
                    population: safeN,
                    successes: enablers,
                    draws: min(7, safeN),
                    minimum: 1
                )
                traitRows.append(
                    TraitEnablerRow(
                        payoffCard: item.card,
                        payoffCopies: item.count,
                        requiredTrait: reqTrait,
                        enablerCopies: enablers,
                        deckSize: deckSize,
                        openingEnablerOdds: openOdds,
                        turnTwoEnablerOdds: t2Odds
                    )
                )
            }
        }
        traitRows.sort { lhs, rhs in
            if lhs.isUnderSupported != rhs.isUnderSupported { return lhs.isUnderSupported }
            if lhs.enablerCopies != rhs.enablerCopies { return lhs.enablerCopies < rhs.enablerCopies }
            return lhs.payoffCard.code < rhs.payoffCard.code
        }
        let underSupported = traitRows.filter(\.isUnderSupported)

        // 2. Burst Breakdown by Primary Card Type
        var burstByTypeMap: [CardType: Int] = [:]
        var totalBursts = 0
        for item in consolidated where item.card.hasBurst {
            burstByTypeMap[item.card.primaryType, default: 0] += item.count
            totalBursts += item.count
        }
        let burstByType: [BurstTypeBreakdown] = CardType.mainDeckTypes.compactMap { type in
            let count = burstByTypeMap[type] ?? 0
            guard count > 0 else { return nil }
            let share = totalBursts > 0 ? Double(count) / Double(totalBursts) : 0
            let shieldOdds = HypergeometricMath.probabilityAtLeast(
                population: safeN,
                successes: count,
                draws: min(HypergeometricMath.shieldCount, safeN),
                minimum: 1
            )
            return BurstTypeBreakdown(
                type: type,
                count: count,
                shareOfBursts: share,
                atLeastOneInSixShields: shieldOdds
            )
        }

        // 3. Unit Combat Efficiency vs Format Baseline
        let unitItems = consolidated.filter { $0.card.isUnit }
        let groupedUnits = Dictionary(grouping: unitItems) { $0.card.level }
        var combatRows: [LevelCombatComparison] = []
        var deckEffSum = 0.0
        var deckUnitTotal = 0
        var formatEffWeightedSum = 0.0

        for level in groupedUnits.keys.sorted() {
            let items = groupedUnits[level] ?? []
            let copies = items.reduce(0) { $0 + $1.count }
            guard copies > 0 else { continue }

            let avgAP = Double(items.reduce(0) { $0 + $1.card.ap * $1.count }) / Double(copies)
            let avgHP = Double(items.reduce(0) { $0 + $1.card.hp * $1.count }) / Double(copies)
            let eff = items.reduce(0.0) { sum, item in
                sum + (Double(item.card.ap + item.card.hp) / Double(max(item.card.cost, 1))) * Double(item.count)
            } / Double(copies)

            let fmt = baseline.byLevel[level]
            let fmtAP = fmt?.averageAP ?? baseline.overallAverageAP
            let fmtHP = fmt?.averageHP ?? baseline.overallAverageHP
            let fmtEff = fmt?.averageEfficiencyPerCost ?? eff

            deckEffSum += eff * Double(copies)
            formatEffWeightedSum += fmtEff * Double(copies)
            deckUnitTotal += copies

            combatRows.append(
                LevelCombatComparison(
                    level: level,
                    deckUnitCopies: copies,
                    deckAverageAP: avgAP,
                    deckAverageHP: avgHP,
                    deckStatTotal: avgAP + avgHP,
                    deckEfficiencyPerCost: eff,
                    formatAverageAP: fmtAP,
                    formatAverageHP: fmtHP,
                    formatStatTotal: fmtAP + fmtHP,
                    formatEfficiencyPerCost: fmtEff
                )
            )
        }

        let deckOverallEff = deckUnitTotal > 0 ? deckEffSum / Double(deckUnitTotal) : 0
        let formatOverallEff = deckUnitTotal > 0 ? formatEffWeightedSum / Double(deckUnitTotal) : 0

        return AdvancedSynergyReport(
            traitEnablers: traitRows,
            underSupportedTraitPayoffs: underSupported,
            burstByType: burstByType,
            combatByLevel: combatRows,
            deckOverallEfficiency: deckOverallEff,
            formatOverallEfficiency: formatOverallEff
        )
    }
}
