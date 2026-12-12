import Foundation

nonisolated struct CatalogDocument: Codable, Sendable {
    let schemaVersion: Int
    let cards: [Card]
}

nonisolated struct CardLink: Codable, Hashable, Sendable {
    let pilots: [String]
    let traits: [String]

    var isEmpty: Bool {
        pilots.isEmpty && traits.isEmpty
    }

    var displaySummary: String {
        let parts = pilots + traits.map { "(\($0))" }
        return parts.joined(separator: " / ")
    }
}

nonisolated struct CardKeyword: Codable, Hashable, Sendable, Identifiable {
    let name: CardKeywordName
    let value: Int?

    var id: String { displayLabel }

    var displayLabel: String {
        if let value {
            "\(name.rawValue) \(value)"
        } else {
            name.rawValue
        }
    }
}

nonisolated struct CardEffect: Codable, Hashable, Sendable {
    let triggers: [String]
    let cost: Int
    let description: String
}

nonisolated struct CardVariant: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let rarity: String
    let imageName: String

    var displayRarity: String {
        rarity.isEmpty ? "Standard" : rarity
    }
}

nonisolated struct Card: Codable, Hashable, Sendable, Identifiable {
    let code: String
    let setCode: String
    let name: String
    let section: DeckSection
    let cost: Int
    let level: Int
    let color: GundamColor?
    let types: [CardType]
    let ap: Int
    let hp: Int
    let traits: [String]
    let zone: CardZone?
    let pilotName: String?
    let link: CardLink
    let triggers: [String]
    let hasBurst: Bool
    let keywords: [CardKeyword]
    let tokenCodes: [String]
    let referencedTraits: [String]
    let effects: [CardEffect]
    let variants: [CardVariant]

    var id: String { code }

    var primaryType: CardType {
        types.first ?? .unit
    }

    var isUnit: Bool { types.contains(.unit) }
    var isPilot: Bool { types.contains(.pilot) }
    var isCommand: Bool { types.contains(.command) }
    var isBase: Bool { types.contains(.base) }
    var isDualPilotCommand: Bool { isPilot && isCommand }

    var hasLinkRequirements: Bool { !link.isEmpty }

    var defaultVariant: CardVariant {
        variants.first ?? CardVariant(id: "\(code)-0", rarity: "", imageName: "\(code)-0.webp")
    }

    var typeDisplayLabel: String {
        types.map(\.displayName).joined(separator: " / ")
    }

    func variant(for id: String?) -> CardVariant {
        guard let id, !id.isEmpty else { return defaultVariant }
        return variants.first(where: { $0.id == id }) ?? defaultVariant
    }

    func matchesLink(with pilotCard: Card) -> Bool {
        guard !link.isEmpty, pilotCard.isPilot else { return false }
        if let pName = pilotCard.pilotName, !pName.isEmpty {
            let normalizedPilot = pName.casefoldNormalized
            if link.pilots.contains(where: { $0.casefoldNormalized == normalizedPilot }) {
                return true
            }
        }
        if !link.traits.isEmpty && !pilotCard.traits.isEmpty {
            let pilotTraitSet = Set(pilotCard.traits.map(\.casefoldNormalized))
            if link.traits.contains(where: { pilotTraitSet.contains($0.casefoldNormalized) }) {
                return true
            }
        }
        return false
    }
}

nonisolated extension String {
    var casefoldNormalized: String {
        trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
