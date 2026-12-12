import Foundation
import SwiftData

@Model
final class DeckSnapshot {
    var id: UUID = UUID()
    var versionNumber: Int = 1
    var label: String = ""
    var changeNote: String = ""
    var entriesPayload: Data = Data()
    var createdAt: Date = Date()
    var deck: Deck?

    init(
        versionNumber: Int = 1,
        label: String = "",
        changeNote: String = "",
        entries: [SnapshotCardEntry] = [],
        createdAt: Date = Date(),
        deck: Deck? = nil
    ) {
        self.id = UUID()
        self.versionNumber = versionNumber
        self.label = label
        self.changeNote = changeNote
        self.entriesPayload = (try? JSONEncoder().encode(entries)) ?? Data()
        self.createdAt = createdAt
        self.deck = deck
    }

    var decodedEntries: [SnapshotCardEntry] {
        guard !entriesPayload.isEmpty else { return [] }
        return (try? JSONDecoder().decode([SnapshotCardEntry].self, from: entriesPayload)) ?? []
    }

    var displayTitle: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "v\(versionNumber)" : "v\(versionNumber) · \(trimmed)"
    }
}
