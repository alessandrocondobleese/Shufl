import Foundation

nonisolated enum CardSortOrder: String, CaseIterable, Hashable, Sendable, Identifiable {
    case codeAscending = "Code"
    case levelAscending = "Level ↑"
    case levelDescending = "Level ↓"
    case costAscending = "Cost ↑"
    case costDescending = "Cost ↓"
    case apDescending = "AP ↓"
    case hpDescending = "HP ↓"
    case nameAscending = "Name"

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .codeAscending: String(localized: "Code")
        case .levelAscending: String(localized: "Level ↑")
        case .levelDescending: String(localized: "Level ↓")
        case .costAscending: String(localized: "Cost ↑")
        case .costDescending: String(localized: "Cost ↓")
        case .apDescending: String(localized: "AP ↓")
        case .hpDescending: String(localized: "HP ↓")
        case .nameAscending: String(localized: "Name")
        }
    }
}

nonisolated struct CardFilter: Hashable, Sendable {
    var searchText: String = ""
    var sectionScope: DeckSection? = nil
    var colors: Set<GundamColor> = []
    var includeColorless: Bool = false
    var types: Set<CardType> = []
    var costs: Set<Int> = []
    var levels: Set<Int> = []
    var zones: Set<CardZone> = []
    var sets: Set<String> = []
    var traits: Set<String> = []
    var triggers: Set<String> = []
    var keywords: Set<CardKeywordName> = []
    var onlyBurst: Bool = false
    var onlyWithLink: Bool = false
    var onlyDualPilotCommand: Bool = false
    var minAP: Int? = nil
    var minHP: Int? = nil
    var linkQuery: String = ""
    var sortOrder: CardSortOrder = .codeAscending

    var isActive: Bool {
        !colors.isEmpty
            || includeColorless
            || !types.isEmpty
            || !costs.isEmpty
            || !levels.isEmpty
            || !zones.isEmpty
            || !sets.isEmpty
            || !traits.isEmpty
            || !triggers.isEmpty
            || !keywords.isEmpty
            || onlyBurst
            || onlyWithLink
            || onlyDualPilotCommand
            || minAP != nil
            || minHP != nil
            || !linkQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var activeFilterCount: Int {
        var count = 0
        if !colors.isEmpty || includeColorless { count += 1 }
        if !types.isEmpty { count += 1 }
        if !costs.isEmpty { count += 1 }
        if !levels.isEmpty { count += 1 }
        if !zones.isEmpty { count += 1 }
        if !sets.isEmpty { count += 1 }
        if !traits.isEmpty { count += 1 }
        if !triggers.isEmpty { count += 1 }
        if !keywords.isEmpty { count += 1 }
        if onlyBurst { count += 1 }
        if onlyWithLink { count += 1 }
        if onlyDualPilotCommand { count += 1 }
        if minAP != nil || minHP != nil { count += 1 }
        if !linkQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { count += 1 }
        return count
    }

    mutating func clearFilters(keepSectionScope: Bool = true) {
        let scope = keepSectionScope ? sectionScope : nil
        self = CardFilter(searchText: searchText, sectionScope: scope, sortOrder: sortOrder)
    }

    func matches(
        _ card: Card,
        precomputedSearchText: String? = nil,
        normalizedNeedle: String? = nil,
        normalizedLinkNeedle: String? = nil
    ) -> Bool {
        if let sectionScope, card.section != sectionScope {
            return false
        }

        if !colors.isEmpty || includeColorless {
            if let cardColor = card.color {
                if !colors.contains(cardColor) { return false }
            } else if !includeColorless {
                return false
            }
        }

        if !types.isEmpty && types.isDisjoint(with: card.types) {
            return false
        }

        if !costs.isEmpty && !costs.contains(card.cost) {
            return false
        }

        if !levels.isEmpty && !levels.contains(card.level) {
            return false
        }

        // Inclusive zone matching: Space matches Space AND Space/Earth; Earth matches Earth AND Space/Earth.
        if !zones.isEmpty {
            guard let zone = card.zone else { return false }
            let zoneMatches: Bool
            switch zone {
            case .space:
                zoneMatches = zones.contains(.space)
            case .earth:
                zoneMatches = zones.contains(.earth)
            case .spaceEarth:
                zoneMatches = zones.contains(.spaceEarth) || zones.contains(.space) || zones.contains(.earth)
            }
            if !zoneMatches { return false }
        }

        if !sets.isEmpty && !sets.contains(card.setCode) {
            return false
        }

        if !traits.isEmpty && traits.isDisjoint(with: card.traits) {
            return false
        }

        if !triggers.isEmpty && triggers.isDisjoint(with: card.triggers) {
            return false
        }

        if !keywords.isEmpty {
            if !card.keywords.contains(where: { keywords.contains($0.name) }) { return false }
        }

        if onlyBurst && !card.hasBurst {
            return false
        }

        if onlyWithLink && !card.hasLinkRequirements {
            return false
        }

        if onlyDualPilotCommand && !card.isDualPilotCommand {
            return false
        }

        if let minAP {
            guard card.isUnit || card.isUnitToken || card.isPilot, card.ap >= minAP else { return false }
        }

        if let minHP {
            guard card.isUnit || card.isUnitToken || card.isPilot || card.isBaseLike, card.hp >= minHP else { return false }
        }

        let linkNeedle = normalizedLinkNeedle ?? linkQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !linkNeedle.isEmpty {
            let matchesLinkPilot = card.link.pilots.contains { $0.lowercased().contains(linkNeedle) }
            let matchesLinkTrait = card.link.traits.contains { $0.lowercased().contains(linkNeedle) }
            let matchesOwnPilot = card.pilotName?.lowercased().contains(linkNeedle) ?? false
            if !(matchesLinkPilot || matchesLinkTrait || matchesOwnPilot) {
                return false
            }
        }

        let needle = normalizedNeedle ?? searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            if let haystack = precomputedSearchText {
                if !haystack.contains(needle) {
                    return false
                }
            } else {
                let matchesName = card.name.localizedCaseInsensitiveContains(needle)
                let matchesCode = card.code.localizedCaseInsensitiveContains(needle)
                let matchesPilot = card.pilotName?.localizedCaseInsensitiveContains(needle) ?? false
                let matchesTrait = card.traits.contains { $0.localizedCaseInsensitiveContains(needle) }
                let matchesLink = card.link.pilots.contains { $0.localizedCaseInsensitiveContains(needle) }
                    || card.link.traits.contains { $0.localizedCaseInsensitiveContains(needle) }
                let matchesEffect = card.effects.contains { $0.description.localizedCaseInsensitiveContains(needle) }
                if !(matchesName || matchesCode || matchesPilot || matchesTrait || matchesLink || matchesEffect) {
                    return false
                }
            }
        }

        return true
    }

    func apply(to cards: [Card], searchIndex: [String: String]? = nil) -> [Card] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let linkNeedle = linkQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = cards.filter {
            matches(
                $0,
                precomputedSearchText: searchIndex?[$0.code],
                normalizedNeedle: needle,
                normalizedLinkNeedle: linkNeedle
            )
        }
        return filtered.sorted { lhs, rhs in
            switch sortOrder {
            case .codeAscending:
                return lhs.code < rhs.code
            case .levelAscending:
                return (lhs.level, lhs.cost, lhs.code) < (rhs.level, rhs.cost, rhs.code)
            case .levelDescending:
                return (lhs.level, lhs.cost, rhs.code) > (rhs.level, rhs.cost, lhs.code)
            case .costAscending:
                return (lhs.cost, lhs.level, lhs.code) < (rhs.cost, rhs.level, rhs.code)
            case .costDescending:
                return (lhs.cost, lhs.level, rhs.code) > (rhs.cost, rhs.level, lhs.code)
            case .apDescending:
                return (lhs.ap, lhs.hp, rhs.code) > (rhs.ap, rhs.hp, lhs.code)
            case .hpDescending:
                return (lhs.hp, lhs.ap, rhs.code) > (rhs.hp, rhs.ap, lhs.code)
            case .nameAscending:
                return (lhs.name, lhs.code) < (rhs.name, rhs.code)
            }
        }
    }
}
