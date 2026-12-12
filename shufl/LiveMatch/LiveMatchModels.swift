import Foundation

nonisolated enum LiveMatchMode: String, CaseIterable, Hashable, Sendable, Identifiable {
    case soloCopilot
    case tabletop2P

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .soloCopilot: "Solo Copilot"
        case .tabletop2P: "Tabletop 2P"
        }
    }

    var subtitle: String {
        switch self {
        case .soloCopilot: "Private board + live deck tracker & draw odds"
        case .tabletop2P: "Face-to-face rotated counters (hides your deck)"
        }
    }

    var systemImage: String {
        switch self {
        case .soloCopilot: "person.fill.viewfinder"
        case .tabletop2P: "rectangle.split.1x2.fill"
        }
    }
}

nonisolated enum RoundTimerPreset: Int, CaseIterable, Hashable, Sendable, Identifiable {
    case off = 0
    case min30 = 30
    case min35 = 35
    case min45 = 45

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .off: "No Timer"
        case .min30: "30m"
        case .min35: "35m"
        case .min45: "45m"
        }
    }

    var totalSeconds: Int { rawValue * 60 }
}

nonisolated struct PlayerBoardState: Hashable, Sendable {
    static let maxShields = 6
    static let maxResources = 10
    static let exBaseName = "EX Base"
    static let exBaseHP = 3

    var shields: Int
    var baseName: String?
    var baseHP: Int
    var baseMaxHP: Int
    var resources: Int
    var hasEXResource: Bool

    var effectiveLevel: Int {
        resources + (hasEXResource ? 1 : 0)
    }

    var hasActiveBase: Bool {
        baseName != nil && baseHP > 0
    }

    static func initial(goingFirst: Bool) -> PlayerBoardState {
        PlayerBoardState(
            shields: maxShields,
            baseName: exBaseName,
            baseHP: exBaseHP,
            baseMaxHP: exBaseHP,
            resources: 1,
            hasEXResource: !goingFirst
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

nonisolated struct LiveMatchUndoSnapshot: Hashable, Sendable {
    let turnNumber: Int
    let yourBoard: PlayerBoardState
    let opponentBoard: PlayerBoardState
    let seenByCardCode: [String: Int]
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
            "You win High Roll — choose 1st or 2nd"
        case .opponent:
            "Opponent wins High Roll — they choose 1st or 2nd"
        case .tie:
            "Tie (\(yourTotal)–\(opponentTotal)) — roll again"
        }
    }
}
