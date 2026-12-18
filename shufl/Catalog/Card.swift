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
    let label: String?
    let sourceURL: String?

    init(
        id: String,
        rarity: String,
        imageName: String,
        label: String? = nil,
        sourceURL: String? = nil
    ) {
        self.id = id
        self.rarity = rarity
        self.imageName = imageName
        self.label = label
        self.sourceURL = sourceURL
    }

    var displayRarity: String {
        rarity.isEmpty ? String(localized: "Standard") : rarity
    }

    var displayLabel: String {
        if let label, !label.isEmpty {
            return "\(displayRarity) · \(label)"
        }
        return displayRarity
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
    var isPurePilot: Bool { isPilot && !isCommand }
    var isPureCommand: Bool { isCommand && !isPilot }
    var isUnitToken: Bool { types.contains(.unitToken) }
    var isEXBase: Bool { types.contains(.exBase) }
    var isResourceLike: Bool { types.contains(.resource) || types.contains(.exResource) }
    var isBaseLike: Bool { isBase || isEXBase }

    var hasLinkRequirements: Bool { !link.isEmpty }

    var commandTimingLabel: String? {
        guard isCommand else { return nil }
        let hasMain = triggers.contains("Main")
        let hasAction = triggers.contains("Action")
        switch (hasMain, hasAction) {
        case (true, true): return "Main · Action"
        case (true, false): return "Main"
        case (false, true): return "Action"
        case (false, false): return nil
        }
    }

    /// Effects excluding vanilla placeholder `"-"` rows.
    var visibleEffects: [CardEffect] {
        effects.filter { eff in
            let trimmed = eff.description.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && trimmed != "-"
        }
    }

    var isBlocker: Bool {
        keywords.contains(where: { $0.name == .blocker })
    }

    /// True if this card is a Command with an `[Action]` timing window (legal during Opponent's Turn 1).
    var isActionPlayable: Bool {
        isCommand && triggers.contains(where: { $0.localizedCaseInsensitiveContains("Action") })
    }

    /// True if this Command provides board-independent utility on Turn 1–2 (draw, filter/search, token deploy, or resource ramp),
    /// excluding situational buff/damage/heal Commands that require Units already on board.
    var isDrawOrRampCommand: Bool {
        guard isCommand else { return false }
        let hasMain = triggers.contains(where: { $0.localizedCaseInsensitiveContains("Main") })
        let hasAction = triggers.contains(where: { $0.localizedCaseInsensitiveContains("Action") })
        guard hasMain || (!hasAction && !triggers.isEmpty) || triggers.isEmpty else { return false }

        let combined = visibleEffects.map(\.description).joined(separator: " ").lowercased()
        // Must have a proactive empty-board payoff (draw, look at top, deploy token, place resource/EX resource)
        let hasProactivePayoff =
            combined.contains("draw ")
            || combined.contains("look at the top")
            || combined.contains("deploy ")
            || combined.contains("place 1 ex resource")
            || combined.contains("place up to 1 ex resource")
            || combined.contains("resource area")
        guard hasProactivePayoff else { return false }

        // Reject cards that require targeting an existing Unit on board before doing anything
        let requiresTargetUnit =
            combined.contains("choose 1 of your ")
            || combined.contains("choose 1 enemy ")
            || combined.contains("choose up to 1 enemy ")
            || combined.contains("choose 1 active ")
            || combined.contains("choose 1 rested ")
            || combined.contains("choose 1 link unit")
        return !requiresTargetUnit
    }

    /// Official empty-board proactive early play:
    /// Units, Bases, and board-independent Main Commands (Draw / Filter / Token / Ramp).
    /// Excludes pure Pilots (need a Unit to pair), Action-only Commands, and situational Unit-targeted Commands.
    var isProactiveEarlyPlay: Bool {
        if isUnit || isBase { return true }
        return isDrawOrRampCommand
    }

    /// Compact Gundam TCG stat summary tailored to the card's role.
    var compactStatLabel: String? {
        if isResourceLike {
            return nil
        }
        if isUnit || isUnitToken {
            return "\(ap)/\(hp)"
        }
        if isPilot {
            return "+\(ap)/+\(hp)"
        }
        if isBaseLike {
            return "\(hp) HP"
        }
        return commandTimingLabel
    }

    var defaultVariant: CardVariant {
        variants.first ?? CardVariant(id: "\(code)-0", rarity: "", imageName: "\(code)-0.webp")
    }

    var typeDisplayLabel: String {
        if isDualPilotCommand {
            return "Pilot / Command"
        }
        return types.map(\.displayName).joined(separator: " / ")
    }

    func variant(for id: String?) -> CardVariant {
        guard let id, !id.isEmpty else { return defaultVariant }
        return variants.first(where: { $0.id == id }) ?? defaultVariant
    }

    /// Official Gundam TCG CR 3-2-6-4:
    /// Bracketed Pilot name Link requirements match any Pilot whose name contains the required name
    /// at word boundaries (e.g. `[Elan Ceres]` matches `Elan Ceres (Enhanced Person Number 4)`
    /// while `[Allelujah Haptism]` does NOT match `Hallelujah Haptism`).
    func matchesLink(with pilotCard: Card) -> Bool {
        guard !link.isEmpty, pilotCard.isPilot else { return false }
        if let pName = pilotCard.pilotName, !pName.isEmpty {
            let normalizedPilot = pName.casefoldNormalized
            if link.pilots.contains(where: { normalizedPilot.containsWordBoundaryPhrase($0.casefoldNormalized) }) {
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

    func containsWordBoundaryPhrase(_ phrase: String) -> Bool {
        guard !phrase.isEmpty else { return false }
        if self == phrase { return true }
        var searchStart = startIndex
        while let range = self.range(of: phrase, range: searchStart..<endIndex) {
            let leftOK: Bool = {
                if range.lowerBound == startIndex { return true }
                let prev = self[index(before: range.lowerBound)]
                return !prev.isLetter && !prev.isNumber
            }()
            let rightOK: Bool = {
                if range.upperBound == endIndex { return true }
                let next = self[range.upperBound]
                return !next.isLetter && !next.isNumber
            }()
            if leftOK && rightOK { return true }
            searchStart = range.upperBound
        }
        return false
    }
}
