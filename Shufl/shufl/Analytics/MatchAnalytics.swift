import Foundation

nonisolated enum MatchTimeWindow: String, CaseIterable, Hashable, Sendable, Identifiable {
    case all = "All Time"
    case last10 = "Last 10"
    case last25 = "Last 25"
    case last30Days = "30 Days"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .all: String(localized: "All Time")
        case .last10: String(localized: "Last 10")
        case .last25: String(localized: "Last 25")
        case .last30Days: String(localized: "30 Days")
        }
    }

    func apply(to matches: [MatchRecordSnapshot], now: Date = Date()) -> [MatchRecordSnapshot] {
        let newestFirst = matches.sorted { $0.playedAt > $1.playedAt }
        switch self {
        case .all:
            return newestFirst
        case .last10:
            return Array(newestFirst.prefix(10))
        case .last25:
            return Array(newestFirst.prefix(25))
        case .last30Days:
            let cutoff = now.addingTimeInterval(-30 * 24 * 60 * 60)
            return newestFirst.filter { $0.playedAt >= cutoff }
        }
    }
}

nonisolated enum SampleConfidence: String, Hashable, Sendable {
    case low = "Low"
    case moderate = "Med"
    case high = "High"
}

nonisolated struct MatchRecordSnapshot: Hashable, Sendable, Identifiable {
    let id: UUID
    let deckID: UUID?
    let deckName: String
    let deckVersionNumber: Int
    let outcome: MatchOutcome
    let turnOrder: TurnOrder
    let opponentColors: [GundamColor]
    let opponentArchetype: String
    let didMulligan: Bool
    let context: MatchContext
    let keyCardCode: String?
    let playedAt: Date
    let isRulesDispute: Bool

    init(
        id: UUID,
        deckID: UUID?,
        deckName: String,
        deckVersionNumber: Int,
        outcome: MatchOutcome,
        turnOrder: TurnOrder,
        opponentColors: [GundamColor],
        opponentArchetype: String,
        didMulligan: Bool,
        context: MatchContext,
        keyCardCode: String?,
        playedAt: Date,
        isRulesDispute: Bool = false
    ) {
        self.id = id
        self.deckID = deckID
        self.deckName = deckName
        self.deckVersionNumber = deckVersionNumber
        self.outcome = outcome
        self.turnOrder = turnOrder
        self.opponentColors = opponentColors
        self.opponentArchetype = opponentArchetype
        self.didMulligan = didMulligan
        self.context = context
        self.keyCardCode = keyCardCode
        self.playedAt = playedAt
        self.isRulesDispute = isRulesDispute
    }

    var normalizedArchetype: String {
        let trimmed = opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if !opponentColors.isEmpty {
            return opponentColors.map(\.localizedName).joined(separator: " / ")
        }
        return String(localized: "Unspecified")
    }

    var colorPairKey: String {
        let sorted = GundamColor.allCases.filter { opponentColors.contains($0) }
        guard !sorted.isEmpty else { return String(localized: "Unspecified") }
        return sorted.map(\.localizedName).joined(separator: " / ")
    }
}

nonisolated struct RecordSplit: Hashable, Sendable {
    let wins: Int
    let losses: Int
    let draws: Int

    var total: Int { wins + losses + draws }
    var decided: Int { wins + losses }

    /// Win rate across all matches (wins / total).
    var winRate: Double {
        guard total > 0 else { return 0 }
        return Double(wins) / Double(total)
    }

    var recordString: String {
        draws > 0 ? "\(wins)-\(losses)-\(draws)" : "\(wins)-\(losses)"
    }

    var confidence: SampleConfidence {
        if total >= 15 { return .high }
        if total >= 5 { return .moderate }
        return .low
    }

    /// 90% Wilson score confidence interval (z = 1.6449) for winrate reliability.
    var wilsonBounds: (lower: Double, upper: Double) {
        guard total > 0 else { return (0, 0) }
        let n = Double(total)
        let p = winRate
        let z = 1.6448536
        let z2 = z * z
        let denom = 1.0 + z2 / n
        let center = (p + z2 / (2.0 * n)) / denom
        let margin = (z * sqrt((p * (1.0 - p) + z2 / (4.0 * n)) / n)) / denom
        return (max(0, center - margin), min(1, center + margin))
    }

    static let empty = RecordSplit(wins: 0, losses: 0, draws: 0)
}

nonisolated struct MatchupStatRow: Hashable, Sendable, Identifiable {
    let label: String
    let colors: [GundamColor]
    let record: RecordSplit
    let goingFirst: RecordSplit
    let goingSecond: RecordSplit

    var id: String { label }
}

nonisolated struct DeckRankingRow: Hashable, Sendable, Identifiable {
    let deckID: UUID?
    let deckName: String
    let record: RecordSplit
    let goingFirst: RecordSplit
    let goingSecond: RecordSplit
    let lastPlayedAt: Date

    var id: String { deckID?.uuidString ?? deckName }
}

nonisolated struct VersionStatRow: Hashable, Sendable, Identifiable {
    let versionNumber: Int
    let record: RecordSplit

    var id: Int { versionNumber }
}

nonisolated struct WinRatePoint: Hashable, Sendable, Identifiable {
    let matchIndex: Int
    let date: Date
    let cumulativeWinRate: Double
    let rollingTenWinRate: Double
    let outcome: MatchOutcome

    var id: Int { matchIndex }
}

nonisolated struct KeyCardStatRow: Hashable, Sendable, Identifiable {
    let cardCode: String
    let record: RecordSplit

    var id: String { cardCode }
}

nonisolated struct MatchAnalyticsReport: Hashable, Sendable {
    let overall: RecordSplit
    let goingFirst: RecordSplit
    let goingSecond: RecordSplit
    let withMulligan: RecordSplit
    let keptHand: RecordSplit
    let currentStreak: Int
    let matchupsByArchetype: [MatchupStatRow]
    let matchupsByColorPair: [MatchupStatRow]
    let deckRankings: [DeckRankingRow]
    let byVersion: [VersionStatRow]
    let trend: [WinRatePoint]
    let keyCards: [KeyCardStatRow]
    let excludedIrregularCount: Int
}

nonisolated enum MatchAnalytics {
    static func analyze(matches: [MatchRecordSnapshot], includeIrregular: Bool = false) -> MatchAnalyticsReport {
        let excludedIrregularCount = includeIrregular ? 0 : matches.filter(\.isRulesDispute).count
        let eligible = includeIrregular ? matches : matches.filter { !$0.isRulesDispute }
        let chronological = eligible.sorted { $0.playedAt < $1.playedAt }

        let overall = split(chronological, includeIrregular: true)
        let goingFirst = split(chronological.filter { $0.turnOrder == .first }, includeIrregular: true)
        let goingSecond = split(chronological.filter { $0.turnOrder == .second }, includeIrregular: true)
        let withMulligan = split(chronological.filter(\.didMulligan), includeIrregular: true)
        let keptHand = split(chronological.filter { !$0.didMulligan }, includeIrregular: true)

        // Streak (from most recent backwards)
        var streak = 0
        if let lastOutcome = chronological.last?.outcome, lastOutcome != .draw {
            for item in chronological.reversed() {
                if item.outcome == lastOutcome {
                    streak += (lastOutcome == .win ? 1 : -1)
                } else {
                    break
                }
            }
        }

        // Matchups by archetype (case-insensitive grouping + Going 1st vs Going 2nd splits)
        let archetypeGroups = Dictionary(grouping: chronological) { $0.normalizedArchetype.lowercased() }
        let matchupsByArchetype = archetypeGroups.values.compactMap { items -> MatchupStatRow? in
            guard let displayLabel = items.last?.normalizedArchetype else { return nil }
            let representativeColors = items.last(where: { !$0.opponentColors.isEmpty })?.opponentColors ?? []
            return MatchupStatRow(
                label: displayLabel,
                colors: representativeColors,
                record: split(items, includeIrregular: true),
                goingFirst: split(items.filter { $0.turnOrder == .first }, includeIrregular: true),
                goingSecond: split(items.filter { $0.turnOrder == .second }, includeIrregular: true)
            )
        }
        .sorted { lhs, rhs in
            if lhs.record.total != rhs.record.total { return lhs.record.total > rhs.record.total }
            if lhs.record.winRate != rhs.record.winRate { return lhs.record.winRate > rhs.record.winRate }
            return lhs.label < rhs.label
        }

        // Matchups by color pair (with Going 1st vs Going 2nd splits)
        let colorGroups = Dictionary(grouping: chronological, by: \.colorPairKey)
        let matchupsByColorPair = colorGroups.map { label, items in
            let colors = GundamColor.allCases.filter { color in
                items.first?.opponentColors.contains(color) ?? false
            }
            return MatchupStatRow(
                label: label,
                colors: colors,
                record: split(items, includeIrregular: true),
                goingFirst: split(items.filter { $0.turnOrder == .first }, includeIrregular: true),
                goingSecond: split(items.filter { $0.turnOrder == .second }, includeIrregular: true)
            )
        }
        .sorted { lhs, rhs in
            if lhs.record.total != rhs.record.total { return lhs.record.total > rhs.record.total }
            if lhs.record.winRate != rhs.record.winRate { return lhs.record.winRate > rhs.record.winRate }
            return lhs.label < rhs.label
        }

        // Deck Leaderboard (strict weak ordering: quantized Wilson lower bound -> winRate -> total -> name -> id)
        let deckGroups = Dictionary(grouping: chronological) { $0.deckID?.uuidString ?? $0.deckName }
        let deckRankings: [DeckRankingRow] = deckGroups.values.compactMap { items in
            guard let latest = items.last else { return nil }
            return DeckRankingRow(
                deckID: latest.deckID,
                deckName: latest.deckName,
                record: split(items, includeIrregular: true),
                goingFirst: split(items.filter { $0.turnOrder == .first }, includeIrregular: true),
                goingSecond: split(items.filter { $0.turnOrder == .second }, includeIrregular: true),
                lastPlayedAt: latest.playedAt
            )
        }
        .sorted { lhs, rhs in
            let lWilson = Int((lhs.record.wilsonBounds.lower * 1000.0).rounded())
            let rWilson = Int((rhs.record.wilsonBounds.lower * 1000.0).rounded())
            if lWilson != rWilson { return lWilson > rWilson }
            if lhs.record.winRate != rhs.record.winRate { return lhs.record.winRate > rhs.record.winRate }
            if lhs.record.total != rhs.record.total { return lhs.record.total > rhs.record.total }
            if lhs.deckName != rhs.deckName { return lhs.deckName < rhs.deckName }
            return lhs.id < rhs.id
        }

        // By deck version
        let versionGroups = Dictionary(grouping: chronological, by: \.deckVersionNumber)
        let byVersion = versionGroups.map { version, items in
            VersionStatRow(versionNumber: version, record: split(items, includeIrregular: true))
        }
        .sorted { $0.versionNumber > $1.versionNumber }

        // Chronological cumulative + rolling-10 winrate trend
        var runningWins = 0
        let trend: [WinRatePoint] = chronological.enumerated().map { idx, match in
            if match.outcome == .win { runningWins += 1 }
            let rate = Double(runningWins) / Double(idx + 1)
            let windowStart = max(0, idx - 9)
            let windowSlice = chronological[windowStart...idx]
            let windowWins = windowSlice.filter { $0.outcome == .win }.count
            let rollingRate = Double(windowWins) / Double(windowSlice.count)
            return WinRatePoint(
                matchIndex: idx + 1,
                date: match.playedAt,
                cumulativeWinRate: rate,
                rollingTenWinRate: rollingRate,
                outcome: match.outcome
            )
        }

        // Key / MVP cards
        let keyedMatches = chronological.filter { ($0.keyCardCode?.isEmpty == false) }
        let keyGroups = Dictionary(grouping: keyedMatches) { $0.keyCardCode ?? "" }
        let keyCards = keyGroups.map { code, items in
            KeyCardStatRow(cardCode: code, record: split(items, includeIrregular: true))
        }
        .sorted { lhs, rhs in
            if lhs.record.total != rhs.record.total { return lhs.record.total > rhs.record.total }
            if lhs.record.winRate != rhs.record.winRate { return lhs.record.winRate > rhs.record.winRate }
            return lhs.cardCode < rhs.cardCode
        }

        return MatchAnalyticsReport(
            overall: overall,
            goingFirst: goingFirst,
            goingSecond: goingSecond,
            withMulligan: withMulligan,
            keptHand: keptHand,
            currentStreak: streak,
            matchupsByArchetype: matchupsByArchetype,
            matchupsByColorPair: matchupsByColorPair,
            deckRankings: deckRankings,
            byVersion: byVersion,
            trend: trend,
            keyCards: keyCards,
            excludedIrregularCount: excludedIrregularCount
        )
    }

    static func split(_ items: [MatchRecordSnapshot], includeIrregular: Bool = false) -> RecordSplit {
        var wins = 0
        var losses = 0
        var draws = 0
        for item in items {
            if !includeIrregular && item.isRulesDispute { continue }
            switch item.outcome {
            case .win: wins += 1
            case .loss: losses += 1
            case .draw: draws += 1
            }
        }
        return RecordSplit(wins: wins, losses: losses, draws: draws)
    }
}
