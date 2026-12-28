import Foundation
import SwiftData

@Model
final class Deck {
    var id: UUID = UUID()
    var name: String = "Untitled Deck"
    var notes: String = ""
    var coverCardCode: String?
    var coverVariantID: String?
    var currentVersionNumber: Int = 1
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \DeckEntry.deck)
    var entries: [DeckEntry]? = []

    @Relationship(deleteRule: .cascade, inverse: \DeckSnapshot.deck)
    var snapshots: [DeckSnapshot]? = []

    @Relationship(deleteRule: .nullify, inverse: \MatchRecord.deck)
    var matches: [MatchRecord]? = []

    @Relationship(deleteRule: .nullify, inverse: \MulliganTrainingSample.deck)
    var mulliganSamples: [MulliganTrainingSample]? = []

    init(
        name: String = String(localized: "Untitled Deck"),
        notes: String = "",
        coverCardCode: String? = nil,
        coverVariantID: String? = nil,
        currentVersionNumber: Int = 1,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = UUID()
        self.name = name
        self.notes = notes
        self.coverCardCode = coverCardCode
        self.coverVariantID = coverVariantID
        self.currentVersionNumber = currentVersionNumber
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var safeEntries: [DeckEntry] { entries ?? [] }
    var safeSnapshots: [DeckSnapshot] {
        (snapshots ?? []).sorted { $0.versionNumber < $1.versionNumber }
    }
    var safeMatches: [MatchRecord] {
        (matches ?? []).sorted { $0.playedAt > $1.playedAt }
    }
    var safeMulliganSamples: [MulliganTrainingSample] {
        (mulliganSamples ?? []).sorted { $0.createdAt > $1.createdAt }
    }

    var snapshotEntries: [SnapshotCardEntry] {
        safeEntries.map(\.snapshotEntry)
    }

    func entries(in section: DeckSection) -> [DeckEntry] {
        safeEntries.filter { $0.section == section }
    }

    func totalQuantity(for cardCode: String, in section: DeckSection? = nil) -> Int {
        safeEntries
            .filter { $0.cardCode == cardCode && (section == nil || $0.section == section) }
            .reduce(0) { $0 + $1.quantity }
    }

    func totalCount(in section: DeckSection) -> Int {
        entries(in: section).reduce(0) { $0 + $1.quantity }
    }

    func addCard(
        _ card: Card,
        variant: CardVariant? = nil,
        quantity delta: Int = 1,
        section: DeckSection? = nil,
        in context: ModelContext
    ) {
        let targetSection = section ?? card.section
        let targetVariant = variant ?? card.defaultVariant

        if let existing = safeEntries.first(where: {
            $0.cardCode == card.code && $0.variantID == targetVariant.id && $0.section == targetSection
        }) {
            let newQty = existing.quantity + delta
            if newQty <= 0 {
                removeEntry(existing, in: context)
            } else {
                existing.quantity = newQty
            }
        } else if delta > 0 {
            let entry = DeckEntry(
                cardCode: card.code,
                variantID: targetVariant.id,
                quantity: delta,
                section: targetSection
            )
            context.insert(entry)
            entry.deck = self
            if coverCardCode == nil, targetSection == .main {
                coverCardCode = card.code
                coverVariantID = targetVariant.id
            }
        }
        updatedAt = Date()
    }

    func setQuantity(for entry: DeckEntry, quantity: Int, in context: ModelContext) {
        if quantity <= 0 {
            removeEntry(entry, in: context)
        } else {
            entry.quantity = quantity
            updatedAt = Date()
        }
    }

    func removeEntry(_ entry: DeckEntry, in context: ModelContext) {
        let removedCode = entry.cardCode
        entries?.removeAll { $0.id == entry.id }
        entry.deck = nil
        context.delete(entry)
        if coverCardCode == removedCode && totalQuantity(for: removedCode) == 0 {
            if let fallback = entries(in: .main).first {
                coverCardCode = fallback.cardCode
                coverVariantID = fallback.variantID
            } else {
                coverCardCode = nil
                coverVariantID = nil
            }
        }
        updatedAt = Date()
    }

    func changeVariant(for entry: DeckEntry, to newVariant: CardVariant, in context: ModelContext) {
        guard entry.variantID != newVariant.id else { return }
        if let sibling = safeEntries.first(where: {
            $0.id != entry.id
                && $0.cardCode == entry.cardCode
                && $0.section == entry.section
                && $0.variantID == newVariant.id
        }) {
            sibling.quantity += entry.quantity
            removeEntry(entry, in: context)
        } else {
            entry.variantID = newVariant.id
            updatedAt = Date()
        }
    }

    func saveSnapshot(label: String = "", changeNote: String = "", in context: ModelContext) -> DeckSnapshot {
        let nextVersion = (safeSnapshots.last?.versionNumber ?? 0) + 1
        let snapshot = DeckSnapshot(
            versionNumber: nextVersion,
            label: label,
            changeNote: changeNote,
            entries: snapshotEntries,
            createdAt: Date()
        )
        context.insert(snapshot)
        snapshot.deck = self
        currentVersionNumber = nextVersion + 1
        updatedAt = Date()
        return snapshot
    }

    func restoreSnapshot(_ snapshot: DeckSnapshot, in context: ModelContext) {
        let existing = safeEntries
        entries?.removeAll()
        for entry in existing {
            entry.deck = nil
            context.delete(entry)
        }
        for item in snapshot.decodedEntries where item.quantity > 0 {
            let restored = DeckEntry(
                cardCode: item.cardCode,
                variantID: item.variantID,
                quantity: item.quantity,
                section: item.section
            )
            context.insert(restored)
            restored.deck = self
        }
        if let cover = coverCardCode, totalQuantity(for: cover) == 0 {
            if let fallback = entries(in: .main).first {
                coverCardCode = fallback.cardCode
                coverVariantID = fallback.variantID
            } else {
                coverCardCode = nil
                coverVariantID = nil
            }
        }
        updatedAt = Date()
    }

    /// Canonical fingerprint of Main Deck card codes & consolidated quantities (ignoring art variants, deck name, and notes).
    var canonicalMainDeckSignature: String {
        var counts: [String: Int] = [:]
        for entry in safeEntries where entry.section == .main && entry.quantity > 0 {
            counts[entry.cardCode, default: 0] += entry.quantity
        }
        return counts.keys.sorted().map { "\($0):\(counts[$0] ?? 0)" }.joined(separator: "|")
    }

    func resolvedEntries(using catalog: CardCatalog, section: DeckSection? = nil) -> [ResolvedDeckEntry] {
        safeEntries.compactMap { entry in
            if let section, entry.section != section { return nil }
            guard let card = catalog.card(for: entry.cardCode) else { return nil }
            return ResolvedDeckEntry(
                id: entry.id.uuidString,
                card: card,
                variant: card.variant(for: entry.variantID),
                quantity: entry.quantity,
                section: entry.section
            )
        }
    }

    func activeColors(using catalog: CardCatalog) -> [GundamColor] {
        let set = Set(
            entries(in: .main)
                .compactMap { catalog.card(for: $0.cardCode)?.color }
        )
        return GundamColor.allCases.filter { set.contains($0) }
    }

    func effectiveCover(using catalog: CardCatalog) -> (Card, CardVariant)? {
        if let code = coverCardCode, let card = catalog.card(for: code) {
            return (card, card.variant(for: coverVariantID))
        }
        if let firstMain = entries(in: .main).first, let card = catalog.card(for: firstMain.cardCode) {
            return (card, card.variant(for: firstMain.variantID))
        }
        return nil
    }
}
