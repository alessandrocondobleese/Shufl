import Foundation

nonisolated struct SnapshotCardEntry: Codable, Hashable, Sendable, Identifiable {
    let cardCode: String
    let variantID: String
    let quantity: Int
    let section: DeckSection

    var id: String { "\(section.rawValue)|\(cardCode)|\(variantID)" }
}

nonisolated enum DeckDiffKind: String, Hashable, Sendable {
    case added
    case removed
    case increased
    case decreased
}

nonisolated struct DeckDiffItem: Hashable, Sendable, Identifiable {
    let cardCode: String
    let cardName: String
    let section: DeckSection
    let beforeQuantity: Int
    let afterQuantity: Int

    var id: String { "\(section.rawValue)|\(cardCode)" }

    var delta: Int { afterQuantity - beforeQuantity }

    var kind: DeckDiffKind {
        if beforeQuantity == 0 { return .added }
        if afterQuantity == 0 { return .removed }
        return delta > 0 ? .increased : .decreased
    }
}

nonisolated struct DeckDiffSummary: Hashable, Sendable {
    let items: [DeckDiffItem]

    var isEmpty: Bool { items.isEmpty }
    var totalCardsAdded: Int { items.filter { $0.delta > 0 }.reduce(0) { $0 + $1.delta } }
    var totalCardsRemoved: Int { items.filter { $0.delta < 0 }.reduce(0) { $0 + abs($1.delta) } }
}

nonisolated enum DeckDiffEngine {
    static func diff(
        from before: [SnapshotCardEntry],
        to after: [SnapshotCardEntry],
        cardNameLookup: (String) -> String
    ) -> DeckDiffSummary {
        struct Key: Hashable {
            let section: DeckSection
            let cardCode: String
        }

        var beforeTotals: [Key: Int] = [:]
        for entry in before {
            beforeTotals[Key(section: entry.section, cardCode: entry.cardCode), default: 0] += entry.quantity
        }

        var afterTotals: [Key: Int] = [:]
        for entry in after {
            afterTotals[Key(section: entry.section, cardCode: entry.cardCode), default: 0] += entry.quantity
        }

        let allKeys = Set(beforeTotals.keys).union(afterTotals.keys)
        var items: [DeckDiffItem] = []

        for key in allKeys {
            let oldQty = beforeTotals[key] ?? 0
            let newQty = afterTotals[key] ?? 0
            guard oldQty != newQty else { continue }
            items.append(
                DeckDiffItem(
                    cardCode: key.cardCode,
                    cardName: cardNameLookup(key.cardCode),
                    section: key.section,
                    beforeQuantity: oldQty,
                    afterQuantity: newQty
                )
            )
        }

        items.sort { lhs, rhs in
            if lhs.section != rhs.section { return lhs.section.rawValue < rhs.section.rawValue }
            if (lhs.delta > 0) != (rhs.delta > 0) { return lhs.delta > 0 }
            return lhs.cardCode < rhs.cardCode
        }

        return DeckDiffSummary(items: items)
    }
}
