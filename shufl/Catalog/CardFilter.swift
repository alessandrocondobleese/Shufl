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
        return count
    }

    mutating func clearFilters(keepSectionScope: Bool = true) {
        let scope = keepSectionScope ? sectionScope : nil
        self = CardFilter(searchText: searchText, sectionScope: scope, sortOrder: sortOrder)
    }

    func matches(_ card: Card, precomputedSearchText: String? = nil) -> Bool {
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

        if !zones.isEmpty {
            guard let zone = card.zone, zones.contains(zone) else { return false }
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
            let cardKeywordNames = Set(card.keywords.map(\.name))
            if keywords.isDisjoint(with: cardKeywordNames) { return false }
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

        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let needle = trimmed.lowercased()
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
        let filtered = cards.filter { matches($0, precomputedSearchText: searchIndex?[$0.code]) }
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
