import Foundation

nonisolated enum GundamColor: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case blue = "Blue"
    case green = "Green"
    case red = "Red"
    case white = "White"
    case purple = "Purple"

    var id: String { rawValue }

    var shortCode: String {
        switch self {
        case .blue: "B"
        case .green: "G"
        case .red: "R"
        case .white: "W"
        case .purple: "P"
        }
    }
}

nonisolated enum CardType: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case unit = "UNIT"
    case pilot = "PILOT"
    case command = "COMMAND"
    case base = "BASE"
    case resource = "RESOURCE"
    case exBase = "EX BASE"
    case exResource = "EX RESOURCE"
    case unitToken = "UNIT TOKEN"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .unit: "Unit"
        case .pilot: "Pilot"
        case .command: "Command"
        case .base: "Base"
        case .resource: "Resource"
        case .exBase: "EX Base"
        case .exResource: "EX Resource"
        case .unitToken: "Unit Token"
        }
    }

    var sortOrder: Int {
        switch self {
        case .unit: 0
        case .pilot: 1
        case .command: 2
        case .base: 3
        case .resource: 4
        case .exBase: 5
        case .exResource: 6
        case .unitToken: 7
        }
    }

    static let mainDeckTypes: [CardType] = [.unit, .pilot, .command, .base]
    static let auxiliaryTypes: [CardType] = [.resource, .exBase, .exResource, .unitToken]
}

nonisolated enum CardZone: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case space = "Space"
    case earth = "Earth"
    case spaceEarth = "Space Earth"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .space: "Space"
        case .earth: "Earth"
        case .spaceEarth: "Space / Earth"
        }
    }
}

nonisolated enum DeckSection: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case main
    case resource
    case tokenEX

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .main: "Main Deck"
        case .resource: "Resources"
        case .tokenEX: "Tokens & EX"
        }
    }

    var shortName: String {
        switch self {
        case .main: "Main"
        case .resource: "Resource"
        case .tokenEX: "Tokens/EX"
        }
    }
}

nonisolated enum CardKeywordName: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case blocker = "Blocker"
    case highManeuver = "High-Maneuver"
    case breach = "Breach"
    case firstStrike = "First Strike"
    case repair = "Repair"
    case suppression = "Suppression"
    case support = "Support"

    var id: String { rawValue }
}
