import Foundation

nonisolated struct CurveBucket: Hashable, Sendable, Identifiable {
    let value: Int
    let totalCount: Int
    let countByType: [CardType: Int]

    var id: Int { value }
    var units: Int { countByType[.unit] ?? 0 }
    var pilots: Int { countByType[.pilot] ?? 0 }
    var commands: Int { countByType[.command] ?? 0 }
    var bases: Int { countByType[.base] ?? 0 }
}

nonisolated struct LabelCount: Hashable, Sendable, Identifiable {
    let label: String
    let count: Int

    var id: String { label }
}

nonisolated struct ColorCount: Hashable, Sendable, Identifiable {
    let color: GundamColor?
    let count: Int

    var id: String { color?.rawValue ?? "Colorless" }

    var displayName: String { color?.localizedName ?? String(localized: "Colorless") }
}

nonisolated struct TypeCount: Hashable, Sendable, Identifiable {
    let type: CardType
    let count: Int

    var id: CardType { type }
}

nonisolated struct ZoneCount: Hashable, Sendable, Identifiable {
    let zone: CardZone
    let count: Int

    var id: CardZone { zone }
}

nonisolated struct KeywordCount: Hashable, Sendable, Identifiable {
    let keyword: CardKeywordName
    let count: Int

    var id: CardKeywordName { keyword }
}

nonisolated struct UnitLinkSynergy: Hashable, Sendable, Identifiable {
    let unit: Card
    let unitCopies: Int
    let matchingPilots: [CardCount]
    let totalMatchingPilotCopies: Int
    let openingComboOdds: Double
    let mulliganComboOdds: Double
    let targetLinkLevel: Int
    let minCombinedCost: Int
    let bestLinkedAP: Int
    let bestLinkedHP: Int
    let linkTurnOddsFirst: Double
    let linkTurnOddsSecond: Double

    var id: String { unit.code }
    var isOrphan: Bool { totalMatchingPilotCopies == 0 }
}

nonisolated struct CardCount: Hashable, Sendable, Identifiable {
    let card: Card
    let count: Int

    var id: String { card.code }
}

nonisolated struct LinkSynergyReport: Hashable, Sendable {
    let unitSynergies: [UnitLinkSynergy]
    let orphanUnits: [UnitLinkSynergy]
    let unlinkedPilots: [CardCount]
    let totalLinkedUnitCopies: Int
    let coveredLinkedUnitCopies: Int
    let totalPilotCopies: Int
    let linkedPilotCopies: Int
    let totalLinkPairCount: Int

    var coverageRatio: Double {
        guard totalLinkedUnitCopies > 0 else { return 1.0 }
        return Double(coveredLinkedUnitCopies) / Double(totalLinkedUnitCopies)
    }
}

nonisolated struct UnitCombatStats: Hashable, Sendable {
    let unitCount: Int
    let averageAP: Double
    let averageHP: Double
    let maxAP: Int
    let maxHP: Int
    let apDistribution: [CurveBucket]
    let hpDistribution: [CurveBucket]
}

nonisolated struct DeckAnalyticsReport: Hashable, Sendable {
    let mainDeckCount: Int
    let uniqueCardCount: Int
    let averageCost: Double
    let averageLevel: Double
    let costCurve: [CurveBucket]
    let levelCurve: [CurveBucket]
    let colorBreakdown: [ColorCount]
    let typeBreakdown: [TypeCount]
    let unitCount: Int
    let purePilotCount: Int
    let dualPilotCommandCount: Int
    let pureCommandCount: Int
    let baseCount: Int
    let totalPilotSlotCount: Int
    let totalCommandSlotCount: Int
    let mainOnlyCommandCount: Int
    let actionOnlyCommandCount: Int
    let dualTimingCommandCount: Int
    let baseHPBreakdown: [LabelCount]
    let zoneBreakdown: [ZoneCount]
    let traitCounts: [LabelCount]
    let triggerCounts: [LabelCount]
    let keywordCounts: [KeywordCount]
    let burstOdds: ShieldBurstOdds
    let linkSynergy: LinkSynergyReport
    let unitCombatStats: UnitCombatStats
    let suggestedTokenCodes: [String]
}

nonisolated enum DeckAnalytics {
    static func analyze(entries: [ResolvedDeckEntry]) -> DeckAnalyticsReport {
        let mainEntries = entries.filter { $0.section == .main }

        // Consolidate quantities across alt-art variants of the same card code
        var cardByCode: [String: Card] = [:]
        var qtyByCode: [String: Int] = [:]
        for entry in mainEntries {
            cardByCode[entry.card.code] = entry.card
            qtyByCode[entry.card.code, default: 0] += entry.quantity
        }

        let consolidated: [CardCount] = qtyByCode
            .compactMap { code, count in
                guard count > 0, let card = cardByCode[code] else { return nil }
                return CardCount(card: card, count: count)
            }
            .sorted { ($0.card.level, $0.card.cost, $0.card.code) < ($1.card.level, $1.card.cost, $1.card.code) }

        let totalMain = consolidated.reduce(0) { $0 + $1.count }

        // Curves (Cost & Level) broken down by primary type
        let costCurve = buildCurve(from: consolidated, keyPath: \.cost)
        let levelCurve = buildCurve(from: consolidated, keyPath: \.level)

        let totalCost = consolidated.reduce(0) { $0 + ($1.card.cost * $1.count) }
        let totalLevel = consolidated.reduce(0) { $0 + ($1.card.level * $1.count) }
        let avgCost = totalMain > 0 ? Double(totalCost) / Double(totalMain) : 0
        let avgLevel = totalMain > 0 ? Double(totalLevel) / Double(totalMain) : 0

        // Color breakdown
        var colorMap: [GundamColor?: Int] = [:]
        for item in consolidated {
            colorMap[item.card.color, default: 0] += item.count
        }
        var colorBreakdown: [ColorCount] = GundamColor.allCases.compactMap { color in
            guard let count = colorMap[color], count > 0 else { return nil }
            return ColorCount(color: color, count: count)
        }
        if let colorless = colorMap[nil], colorless > 0 {
            colorBreakdown.append(ColorCount(color: nil, count: colorless))
        }
        colorBreakdown.sort { $0.count > $1.count }

        // Type breakdown (primary type + transparent dual PILOT+COMMAND + Command timing + Base HP splits)
        var primaryTypeMap: [CardType: Int] = [:]
        var unitTypeCount = 0
        var purePilotCount = 0
        var dualPilotCommandCount = 0
        var pureCommandCount = 0
        var baseCount = 0
        var totalPilotSlotCount = 0
        var totalCommandSlotCount = 0
        var mainOnlyCommandCount = 0
        var actionOnlyCommandCount = 0
        var dualTimingCommandCount = 0
        var baseHPMap: [Int: Int] = [:]

        for item in consolidated {
            primaryTypeMap[item.card.primaryType, default: 0] += item.count
            if item.card.isUnit { unitTypeCount += item.count }
            if item.card.isDualPilotCommand {
                dualPilotCommandCount += item.count
            } else if item.card.isPilot {
                purePilotCount += item.count
            } else if item.card.isCommand {
                pureCommandCount += item.count
            }
            if item.card.isBase {
                baseCount += item.count
                baseHPMap[item.card.hp, default: 0] += item.count
            }
            if item.card.isPilot {
                totalPilotSlotCount += item.count
            }
            if item.card.isCommand {
                totalCommandSlotCount += item.count
                let hasMain = item.card.triggers.contains("Main")
                let hasAction = item.card.triggers.contains("Action")
                if hasMain && hasAction {
                    dualTimingCommandCount += item.count
                } else if hasAction {
                    actionOnlyCommandCount += item.count
                } else {
                    mainOnlyCommandCount += item.count
                }
            }
        }
        let typeBreakdown = CardType.mainDeckTypes.compactMap { type -> TypeCount? in
            let count = primaryTypeMap[type] ?? 0
            return count > 0 ? TypeCount(type: type, count: count) : nil
        }
        let baseHPBreakdown = baseHPMap.keys.sorted().map { hp in
            LabelCount(label: "\(hp) HP", count: baseHPMap[hp] ?? 0)
        }

        // Zone breakdown
        var zoneMap: [CardZone: Int] = [:]
        for item in consolidated {
            if let zone = item.card.zone {
                zoneMap[zone, default: 0] += item.count
            }
        }
        let zoneBreakdown = CardZone.allCases.compactMap { zone -> ZoneCount? in
            guard let count = zoneMap[zone], count > 0 else { return nil }
            return ZoneCount(zone: zone, count: count)
        }

        // Traits, Triggers, Keywords, Burst, Tokens
        var traitMap: [String: Int] = [:]
        var triggerMap: [String: Int] = [:]
        var keywordMap: [CardKeywordName: Int] = [:]
        var burstCount = 0
        var tokenSet: Set<String> = []

        for item in consolidated {
            for trait in item.card.traits {
                traitMap[trait, default: 0] += item.count
            }
            for trigger in item.card.triggers {
                triggerMap[trigger, default: 0] += item.count
            }
            for kw in item.card.keywords {
                keywordMap[kw.name, default: 0] += item.count
            }
            if item.card.hasBurst {
                burstCount += item.count
            }
            for tokenCode in item.card.tokenCodes {
                tokenSet.insert(tokenCode)
            }
        }

        let traitCounts = traitMap
            .map { LabelCount(label: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.label) > ($1.count, $0.label) }

        let triggerCounts = triggerMap
            .map { LabelCount(label: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.label) > ($1.count, $0.label) }

        let keywordCounts = keywordMap
            .map { KeywordCount(keyword: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.keyword.rawValue) > ($1.count, $0.keyword.rawValue) }

        let burstOdds = HypergeometricMath.shieldBurstOdds(population: totalMain, burstCount: burstCount)

        // Link Synergy Analysis
        let linkSynergy = analyzeLinks(consolidated: consolidated, deckSize: totalMain)

        // Unit AP / HP Combat Stats
        let unitItems = consolidated.filter { $0.card.isUnit }
        let unitCount = unitItems.reduce(0) { $0 + $1.count }
        let totalAP = unitItems.reduce(0) { $0 + ($1.card.ap * $1.count) }
        let totalHP = unitItems.reduce(0) { $0 + ($1.card.hp * $1.count) }
        let unitCombatStats = UnitCombatStats(
            unitCount: unitCount,
            averageAP: unitCount > 0 ? Double(totalAP) / Double(unitCount) : 0,
            averageHP: unitCount > 0 ? Double(totalHP) / Double(unitCount) : 0,
            maxAP: unitItems.map(\.card.ap).max() ?? 0,
            maxHP: unitItems.map(\.card.hp).max() ?? 0,
            apDistribution: buildCurve(from: unitItems, keyPath: \.ap),
            hpDistribution: buildCurve(from: unitItems, keyPath: \.hp)
        )

        return DeckAnalyticsReport(
            mainDeckCount: totalMain,
            uniqueCardCount: consolidated.count,
            averageCost: avgCost,
            averageLevel: avgLevel,
            costCurve: costCurve,
            levelCurve: levelCurve,
            colorBreakdown: colorBreakdown,
            typeBreakdown: typeBreakdown,
            unitCount: unitTypeCount,
            purePilotCount: purePilotCount,
            dualPilotCommandCount: dualPilotCommandCount,
            pureCommandCount: pureCommandCount,
            baseCount: baseCount,
            totalPilotSlotCount: totalPilotSlotCount,
            totalCommandSlotCount: totalCommandSlotCount,
            mainOnlyCommandCount: mainOnlyCommandCount,
            actionOnlyCommandCount: actionOnlyCommandCount,
            dualTimingCommandCount: dualTimingCommandCount,
            baseHPBreakdown: baseHPBreakdown,
            zoneBreakdown: zoneBreakdown,
            traitCounts: traitCounts,
            triggerCounts: triggerCounts,
            keywordCounts: keywordCounts,
            burstOdds: burstOdds,
            linkSynergy: linkSynergy,
            unitCombatStats: unitCombatStats,
            suggestedTokenCodes: tokenSet.sorted()
        )
    }

    private static func buildCurve(
        from items: [CardCount],
        keyPath: KeyPath<Card, Int>
    ) -> [CurveBucket] {
        guard !items.isEmpty else { return [] }
        let minVal = items.map { $0.card[keyPath: keyPath] }.min() ?? 0
        let maxVal = items.map { $0.card[keyPath: keyPath] }.max() ?? 0

        var map: [Int: [CardType: Int]] = [:]
        for item in items {
            let val = item.card[keyPath: keyPath]
            map[val, default: [:]][item.card.primaryType, default: 0] += item.count
        }

        return (minVal...maxVal).map { val in
            let byType = map[val] ?? [:]
            let total = byType.values.reduce(0, +)
            return CurveBucket(value: val, totalCount: total, countByType: byType)
        }
    }

    private static func analyzeLinks(consolidated: [CardCount], deckSize: Int) -> LinkSynergyReport {
        let linkedUnits = consolidated.filter { $0.card.isUnit && $0.card.hasLinkRequirements }
        let pilots = consolidated.filter { $0.card.isPilot }

        var matchedPilotCodes: Set<String> = []
        var unitSynergies: [UnitLinkSynergy] = []

        for unitItem in linkedUnits {
            let matches = pilots.filter { unitItem.card.matchesLink(with: $0.card) }
            let pilotCopies = matches.reduce(0) { $0 + $1.count }
            for match in matches {
                matchedPilotCodes.insert(match.card.code)
            }
            let effectiveN = max(deckSize, 1)
            let openingCombo = HypergeometricMath.comboProbability(
                population: effectiveN,
                groupA: unitItem.count,
                groupB: pilotCopies,
                draws: HypergeometricMath.openingHandSize
            )
            let mulliganCombo = HypergeometricMath.comboProbabilityWithMulligan(
                population: effectiveN,
                groupA: unitItem.count,
                groupB: pilotCopies,
                handSize: HypergeometricMath.openingHandSize
            )

            let minPilotLevel = matches.map(\.card.level).min() ?? unitItem.card.level
            let targetLevel = max(unitItem.card.level, minPilotLevel)
            let minPilotCost = matches.map(\.card.cost).min() ?? 1
            let minCombinedCost = unitItem.card.cost + minPilotCost
            let bestPilotAP = matches.map(\.card.ap).max() ?? 0
            let bestPilotHP = matches.map(\.card.hp).max() ?? 0
            let seenFirst = HypergeometricMath.cardsSeenForLevel(targetLevel, goingFirst: true, population: effectiveN)
            let seenSecond = HypergeometricMath.cardsSeenForLevel(targetLevel, goingFirst: false, population: effectiveN)
            let linkTurnFirst = HypergeometricMath.comboProbability(
                population: effectiveN,
                groupA: unitItem.count,
                groupB: pilotCopies,
                draws: seenFirst
            )
            let linkTurnSecond = HypergeometricMath.comboProbability(
                population: effectiveN,
                groupA: unitItem.count,
                groupB: pilotCopies,
                draws: seenSecond
            )

            unitSynergies.append(
                UnitLinkSynergy(
                    unit: unitItem.card,
                    unitCopies: unitItem.count,
                    matchingPilots: matches,
                    totalMatchingPilotCopies: pilotCopies,
                    openingComboOdds: openingCombo,
                    mulliganComboOdds: mulliganCombo,
                    targetLinkLevel: targetLevel,
                    minCombinedCost: minCombinedCost,
                    bestLinkedAP: unitItem.card.ap + bestPilotAP,
                    bestLinkedHP: unitItem.card.hp + bestPilotHP,
                    linkTurnOddsFirst: linkTurnFirst,
                    linkTurnOddsSecond: linkTurnSecond
                )
            )
        }

        unitSynergies.sort { lhs, rhs in
            if lhs.isOrphan != rhs.isOrphan { return lhs.isOrphan }
            if lhs.totalMatchingPilotCopies != rhs.totalMatchingPilotCopies {
                return lhs.totalMatchingPilotCopies > rhs.totalMatchingPilotCopies
            }
            return lhs.unit.code < rhs.unit.code
        }

        let orphanUnits = unitSynergies.filter(\.isOrphan)
        let unlinkedPilots = pilots.filter { !matchedPilotCodes.contains($0.card.code) }
        let totalLinkedCopies = unitSynergies.reduce(0) { $0 + $1.unitCopies }
        let coveredCopies = unitSynergies.filter { !$0.isOrphan }.reduce(0) { $0 + $1.unitCopies }
        let totalPilotCopies = pilots.reduce(0) { $0 + $1.count }
        let linkedPilotCopies = pilots
            .filter { matchedPilotCodes.contains($0.card.code) }
            .reduce(0) { $0 + $1.count }
        let totalLinkPairCount = unitSynergies.reduce(0) { $0 + $1.matchingPilots.count }

        return LinkSynergyReport(
            unitSynergies: unitSynergies,
            orphanUnits: orphanUnits,
            unlinkedPilots: unlinkedPilots,
            totalLinkedUnitCopies: totalLinkedCopies,
            coveredLinkedUnitCopies: coveredCopies,
            totalPilotCopies: totalPilotCopies,
            linkedPilotCopies: linkedPilotCopies,
            totalLinkPairCount: totalLinkPairCount
        )
    }
}
