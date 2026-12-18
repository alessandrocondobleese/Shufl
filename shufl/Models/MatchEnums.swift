import Foundation

nonisolated enum MatchOutcome: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case win
    case loss
    case draw

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .win: String(localized: "Win")
        case .loss: String(localized: "Loss")
        case .draw: String(localized: "Draw")
        }
    }

    var shortLabel: String {
        switch self {
        case .win: String(localized: "W")
        case .loss: String(localized: "L")
        case .draw: String(localized: "D")
        }
    }
}

nonisolated enum TurnOrder: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case first
    case second

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .first: String(localized: "Going 1st")
        case .second: String(localized: "Going 2nd (EX)")
        }
    }

    var shortLabel: String {
        switch self {
        case .first: String(localized: "1st")
        case .second: String(localized: "2nd")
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
        case .casual: String(localized: "Casual")
        case .locals: String(localized: "Locals")
        case .tournament: String(localized: "Tournament")
        case .testing: String(localized: "Testing")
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
        case .curvedOut: String(localized: "Smooth Early Turns")
        case .linkSnowball: String(localized: "Big Link Combo")
        case .burstSwing: String(localized: "Shield Burst Swing")
        case .bricked: String(localized: "Bad Draws / Slow Start")
        case .misplay: String(localized: "Mistake / Misplay")
        case .techCard: String(localized: "Clutch Tech Card")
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
