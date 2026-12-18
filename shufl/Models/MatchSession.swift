import Foundation
import SwiftData

@Model
final class MatchSession {
    var id: UUID = UUID()
    var name: String = ""
    var contextRawValue: String = MatchContext.locals.rawValue
    var location: String = ""
    var notes: String = ""
    var date: Date = Date()

    @Relationship(deleteRule: .nullify, inverse: \MatchRecord.session)
    var matches: [MatchRecord]? = []

    init(
        name: String = "",
        context: MatchContext = .locals,
        location: String = "",
        notes: String = "",
        date: Date = Date()
    ) {
        self.id = UUID()
        self.name = name
        self.contextRawValue = context.rawValue
        self.location = location
        self.notes = notes
        self.date = date
    }

    var context: MatchContext {
        get { MatchContext(rawValue: contextRawValue) ?? .locals }
        set { contextRawValue = newValue.rawValue }
    }

    var safeMatches: [MatchRecord] {
        (matches ?? []).sorted { $0.playedAt < $1.playedAt }
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "\(context.displayName) Session") : trimmed
    }
}
