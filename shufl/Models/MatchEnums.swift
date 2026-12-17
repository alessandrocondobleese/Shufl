import Foundation

nonisolated enum MatchOutcome: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case win
    case loss
    case draw

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .win: "Win"
        case .loss: "Loss"
        case .draw: "Draw"
        }
    }

    var shortLabel: String {
        switch self {
        case .win: "W"
        case .loss: "L"
        case .draw: "D"
        }
    }
}

nonisolated enum TurnOrder: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case first
    case second

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .first: "Going 1st"
        case .second: "Going 2nd (EX)"
        }
    }

    var shortLabel: String {
        switch self {
        case .first: "1st"
        case .second: "2nd"
        }
    }
}

nonisolated enum MatchContext: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case casual
    case locals
    case tournament
    case testing

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .casual: "Casual"
        case .locals: "Locals"
        case .tournament: "Tournament"
        case .testing: "Testing"
        }
    }

    var systemImage: String {
        switch self {
        case .casual: "person.2"
        case .locals: "storefront"
        case .tournament: "trophy"
        case .testing: "flask"
        }
    }
}

nonisolated enum MatchDecidingFactor: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case curvedOut = "curved_out"
    case linkSnowball = "link_snowball"
    case burstSwing = "burst_swing"
    case bricked = "bricked"
    case misplay = "misplay"
    case techCard = "tech_card"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .curvedOut: "Smooth Early Turns"
        case .linkSnowball: "Big Link Combo"
        case .burstSwing: "Shield Burst Swing"
        case .bricked: "Bad Draws / Slow Start"
        case .misplay: "Mistake / Misplay"
        case .techCard: "Clutch Tech Card"
        }
    }

    var systemImage: String {
        switch self {
        case .curvedOut: "chart.line.uptrend.xyaxis"
        case .linkSnowball: "link"
        case .burstSwing: "shield.lefthalf.filled.badge.checkmark"
        case .bricked: "exclamationmark.triangle"
        case .misplay: "arrow.uturn.backward"
        case .techCard: "sparkles"
        }
    }
}
