import Foundation

nonisolated struct CurveComparisonPoint: Hashable, Sendable, Identifiable {
    let value: Int
    let countA: Int
    let countB: Int

    var id: Int { value }
    var delta: Int { countB - countA }
}

nonisolated struct DeckComparisonReport: Hashable, Sendable {
    let labelA: String
    let labelB: String
    let reportA: DeckAnalyticsReport
    let reportB: DeckAnalyticsReport
    let levelComparison: [CurveComparisonPoint]
    let costComparison: [CurveComparisonPoint]
    let diff: DeckDiffSummary
    let matchSplitA: RecordSplit?
    let matchSplitB: RecordSplit?

    var avgLevelDelta: Double { reportB.averageLevel - reportA.averageLevel }
    var avgCostDelta: Double { reportB.averageCost - reportA.averageCost }
    var burstCountDelta: Int { reportB.burstOdds.burstCount - reportA.burstOdds.burstCount }
    var linkPairsDelta: Int { reportB.linkSynergy.totalLinkPairCount - reportA.linkSynergy.totalLinkPairCount }
    var unitCountDelta: Int { reportB.unitCombatStats.unitCount - reportA.unitCombatStats.unitCount }
    var winRateDelta: Double? {
        guard let a = matchSplitA, let b = matchSplitB, a.total > 0, b.total > 0 else { return nil }
        return b.winRate - a.winRate
    }
}

nonisolated enum DeckComparator {
    static func compare(
        labelA: String,
        entriesA: [ResolvedDeckEntry],
        labelB: String,
        entriesB: [ResolvedDeckEntry],
        matchSplitA: RecordSplit? = nil,
        matchSplitB: RecordSplit? = nil,
        cardNameLookup: (String) -> String
    ) -> DeckComparisonReport {
        let reportA = DeckAnalytics.analyze(entries: entriesA)
        let reportB = DeckAnalytics.analyze(entries: entriesB)

        let levelComparison = mergeCurves(reportA.levelCurve, reportB.levelCurve)
        let costComparison = mergeCurves(reportA.costCurve, reportB.costCurve)

        let snapA = entriesA.map {
            SnapshotCardEntry(cardCode: $0.card.code, variantID: $0.variant.id, quantity: $0.quantity, section: $0.section)
        }
        let snapB = entriesB.map {
            SnapshotCardEntry(cardCode: $0.card.code, variantID: $0.variant.id, quantity: $0.quantity, section: $0.section)
        }
        let diff = DeckDiffEngine.diff(from: snapA, to: snapB, cardNameLookup: cardNameLookup)

        return DeckComparisonReport(
            labelA: labelA,
            labelB: labelB,
            reportA: reportA,
            reportB: reportB,
            levelComparison: levelComparison,
            costComparison: costComparison,
            diff: diff,
            matchSplitA: matchSplitA,
            matchSplitB: matchSplitB
        )
    }

    private static func mergeCurves(_ curveA: [CurveBucket], _ curveB: [CurveBucket]) -> [CurveComparisonPoint] {
        let mapA = Dictionary(uniqueKeysWithValues: curveA.map { ($0.value, $0.totalCount) })
        let mapB = Dictionary(uniqueKeysWithValues: curveB.map { ($0.value, $0.totalCount) })
        let allValues = Set(mapA.keys).union(mapB.keys)
        guard let minVal = allValues.min(), let maxVal = allValues.max() else { return [] }
        return (minVal...maxVal).map { val in
            CurveComparisonPoint(value: val, countA: mapA[val] ?? 0, countB: mapB[val] ?? 0)
        }
    }
}
