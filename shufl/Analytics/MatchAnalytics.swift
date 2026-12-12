import Foundation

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

    var normalizedArchetype: String {
        let trimmed = opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if !opponentColors.isEmpty {
            return opponentColors.map(\.rawValue).joined(separator: " / ")
        }
        return "Unspecified"
    }

    var colorPairKey: String {
        let sorted = GundamColor.allCases.filter { opponentColors.contains($0) }
        guard !sorted.isEmpty else { return "Unspecified" }
        return sorted.map(\.rawValue).joined(separator: " / ")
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

    static let empty = RecordSplit(wins: 0, losses: 0, draws: 0)
}

nonisolated struct MatchupStatRow: Hashable, Sendable, Identifiable {
    let label: String
    let colors: [GundamColor]
    let record: RecordSplit

    var id: String { label }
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
    let currentStreak: Int // positive = win streak, negative = loss streak
    let matchupsByArchetype: [MatchupStatRow]
    let matchupsByColorPair: [MatchupStatRow]
    let byVersion: [VersionStatRow]
    let trend: [WinRatePoint]
    let keyCards: [KeyCardStatRow]
}

nonisolated enum MatchAnalytics {
    static func analyze(matches: [MatchRecordSnapshot]) -> MatchAnalyticsReport {
        let chronological = matches.sorted { $0.playedAt < $1.playedAt }

        let overall = split(chronological)
        let goingFirst = split(chronological.filter { $0.turnOrder == .first })
        let goingSecond = split(chronological.filter { $0.turnOrder == .second })
        let withMulligan = split(chronological.filter(\.didMulligan))
        let keptHand = split(chronological.filter { !$0.didMulligan })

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

        // Matchups by archetype
        let archetypeGroups = Dictionary(grouping: chronological, by: \.normalizedArchetype)
        let matchupsByArchetype = archetypeGroups.map { label, items in
            let representativeColors = items.last(where: { !$0.opponentColors.isEmpty })?.opponentColors ?? []
            return MatchupStatRow(label: label, colors: representativeColors, record: split(items))
        }
        .sorted { ($0.record.total, $0.record.winRate) > ($1.record.total, $1.record.winRate) }

        // Matchups by color pair
        let colorGroups = Dictionary(grouping: chronological, by: \.colorPairKey)
        let matchupsByColorPair = colorGroups.map { label, items in
            let colors = GundamColor.allCases.filter { color in
                items.first?.opponentColors.contains(color) ?? false
            }
            return MatchupStatRow(label: label, colors: colors, record: split(items))
        }
        .sorted { ($0.record.total, $0.record.winRate) > ($1.record.total, $1.record.winRate) }

        // By deck version
        let versionGroups = Dictionary(grouping: chronological, by: \.deckVersionNumber)
        let byVersion = versionGroups.map { version, items in
            VersionStatRow(versionNumber: version, record: split(items))
        }
        .sorted { $0.versionNumber > $1.versionNumber }

        // Chronological cumulative winrate trend
        var runningWins = 0
        let trend: [WinRatePoint] = chronological.enumerated().map { idx, match in
            if match.outcome == .win { runningWins += 1 }
            let rate = Double(runningWins) / Double(idx + 1)
            return WinRatePoint(
                matchIndex: idx + 1,
                date: match.playedAt,
                cumulativeWinRate: rate,
                outcome: match.outcome
            )
        }

        // Key / MVP cards
        let keyedMatches = chronological.filter { ($0.keyCardCode?.isEmpty == false) }
        let keyGroups = Dictionary(grouping: keyedMatches) { $0.keyCardCode ?? "" }
        let keyCards = keyGroups.map { code, items in
            KeyCardStatRow(cardCode: code, record: split(items))
        }
        .sorted { ($0.record.total, $0.record.winRate) > ($1.record.total, $1.record.winRate) }

        return MatchAnalyticsReport(
            overall: overall,
            goingFirst: goingFirst,
            goingSecond: goingSecond,
            withMulligan: withMulligan,
            keptHand: keptHand,
            currentStreak: streak,
            matchupsByArchetype: matchupsByArchetype,
            matchupsByColorPair: matchupsByColorPair,
            byVersion: byVersion,
            trend: trend,
            keyCards: keyCards
        )
    }

    static func split(_ items: [MatchRecordSnapshot]) -> RecordSplit {
        var wins = 0
        var losses = 0
        var draws = 0
        for item in items {
            switch item.outcome {
            case .win: wins += 1
            case .loss: losses += 1
            case .draw: draws += 1
            }
        }
        return RecordSplit(wins: wins, losses: losses, draws: draws)
    }
}
