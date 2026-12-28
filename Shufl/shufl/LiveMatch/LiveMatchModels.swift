import Foundation

nonisolated enum LiveMatchMode: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case soloCopilot
    case tabletop2P

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .soloCopilot: String(localized: "Solo Copilot")
        case .tabletop2P: String(localized: "Tabletop 2P")
        }
    }

    var subtitle: String {
        switch self {
        case .soloCopilot: String(localized: "Private board + live deck tracker & draw odds")
        case .tabletop2P: String(localized: "Face-to-face rotated counters (hides your deck)")
        }
    }

    var systemImage: String {
        switch self {
        case .soloCopilot: "person.fill.viewfinder"
        case .tabletop2P: "rectangle.split.1x2.fill"
        }
    }
}

nonisolated enum RoundTimerPreset: Int, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case off = 0
    case min30 = 30
    case min35 = 35
    case min45 = 45
    case min60 = 60

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .off: String(localized: "Off")
        case .min30: "30m"
        case .min35: "35m"
        case .min45: "45m"
        case .min60: "60m"
        }
    }

    var totalSeconds: Int { rawValue * 60 }
}

nonisolated enum ActiveTurnPlayer: String, Hashable, Sendable, Codable {
    case you
    case opponent
}

nonisolated struct PlayerBoardState: Hashable, Sendable, Codable {
    static let maxShields = 8
    static let defaultShields = 6
    static let maxResources = 10
    static let maxEXResources = 5
    static let exBaseName = "EX Base"
    static let exBaseHP = 3

    var shields: Int
    var baseName: String?
    var baseHP: Int
    var baseMaxHP: Int
    var resources: Int
    var activeResources: Int
    var exResources: Int

    var hasEXResource: Bool {
        exResources > 0
    }

    var effectiveLevel: Int {
        resources + exResources
    }

    var totalSpendable: Int {
        activeResources + exResources
    }

    var hasActiveBase: Bool {
        baseName != nil && baseHP > 0
    }

    /// Official Gundam TCG tiebreaker #1: remaining Shields + Base card (if active).
    var shieldAndBaseCount: Int {
        shields + (hasActiveBase ? 1 : 0)
    }

    /// Official Gundam TCG start of Turn 1 (Player 1's turn):
    /// - Going 1st starts with 1 active Resource (Lv.1).
    /// - Going 2nd starts with 0 regular Resources + 1 EX Resource (Lv.1 during Opp T1),
    ///   then gains their 1st Resource at the start of their Turn 1 (1 Res + 1 EX = Lv.2).
    static func initial(goingFirst: Bool) -> PlayerBoardState {
        let initialRes = goingFirst ? 1 : 0
        return PlayerBoardState(
            shields: defaultShields,
            baseName: exBaseName,
            baseHP: exBaseHP,
            baseMaxHP: exBaseHP,
            resources: initialRes,
            activeResources: initialRes,
            exResources: goingFirst ? 0 : 1
        )
    }
}

nonisolated struct TrackedCardState: Hashable, Sendable, Identifiable {
    let card: Card
    let variant: CardVariant
    let totalCopies: Int
    var seenCopies: Int
    var isPinned: Bool

    var id: String { card.code }

    var remainingCopies: Int {
        max(0, totalCopies - seenCopies)
    }

    var isDepleted: Bool {
        remainingCopies == 0
    }
}

nonisolated struct LiveCategoryOdds: Hashable, Sendable, Identifiable {
    let label: String
    let remainingCopies: Int
    let nextDrawProbability: Double

    var id: String { label }
}

nonisolated struct LiveLinkOutHint: Hashable, Sendable, Identifiable {
    let unitName: String
    let pilot: TrackedCardState
    let nextDrawProbability: Double

    var id: String { "\(unitName)|\(pilot.card.code)" }
}

nonisolated struct LiveMatchUndoSnapshot: Hashable, Sendable {
    let turnNumber: Int
    let activeTurnPlayer: ActiveTurnPlayer
    let yourBoard: PlayerBoardState
    let opponentBoard: PlayerBoardState
    let seenByCardCode: [String: Int]
    let didMulligan: Bool
    let overtimeExtraTurn: Int
}

nonisolated struct LiveMatchPersistedCard: Hashable, Sendable, Codable {
    let cardCode: String
    let variantID: String
    let totalCopies: Int
    let seenCopies: Int
    let isPinned: Bool
}

nonisolated struct LiveMatchPersistedSnapshot: Hashable, Sendable, Codable {
    let mode: LiveMatchMode
    let selectedDeckID: UUID?
    let selectedDeckName: String
    let selectedDeckVersion: Int
    let goingFirst: Bool
    let didMulligan: Bool
    let timerPreset: RoundTimerPreset
    let opponentColorRawValues: [String]
    let opponentArchetype: String
    let startedAt: Date
    let turnNumber: Int
    let activeTurnPlayer: ActiveTurnPlayer
    let yourBoard: PlayerBoardState
    let opponentBoard: PlayerBoardState
    let trackedCards: [LiveMatchPersistedCard]
    let accumulatedElapsedSeconds: TimeInterval
    let activeSegmentStartedAt: Date?
    let timerAdjustmentSeconds: Int
    let isTimerRunning: Bool
    let overtimeExtraTurn: Int
}

nonisolated enum HighRollWinner: String, Hashable, Sendable {
    case you
    case opponent
    case tie
}

nonisolated struct HighRollResult: Hashable, Sendable {
    let yourDie1: Int
    let yourDie2: Int
    let opponentDie1: Int
    let opponentDie2: Int

    var yourTotal: Int { yourDie1 + yourDie2 }
    var opponentTotal: Int { opponentDie1 + opponentDie2 }

    var winner: HighRollWinner {
        if yourTotal > opponentTotal { return .you }
        if opponentTotal > yourTotal { return .opponent }
        return .tie
    }

    var summaryText: String {
        switch winner {
        case .you:
            String(localized: "You win High Roll — choose 1st or 2nd")
        case .opponent:
            String(localized: "Opponent wins High Roll — they choose 1st or 2nd")
        case .tie:
            String(localized: "Tie (\(yourTotal)–\(opponentTotal)) — roll again")
        }
    }
}
