import Foundation
import SwiftData

@Model
final class MatchRecord {
    var id: UUID = UUID()
    var deckVersionNumber: Int = 1
    var outcomeRawValue: String = MatchOutcome.win.rawValue
    var turnOrderRawValue: String = TurnOrder.first.rawValue
    var opponentColorRawValues: [String] = []
    var opponentArchetype: String = ""
    var didMulligan: Bool = false
    var contextRawValue: String = MatchContext.casual.rawValue
    var keyCardCode: String?
    var notes: String = ""
    var playedAt: Date = Date()

    var deck: Deck?
    var session: MatchSession?

    init(
        deck: Deck? = nil,
        deckVersionNumber: Int? = nil,
        outcome: MatchOutcome = .win,
        turnOrder: TurnOrder = .first,
        opponentColors: [GundamColor] = [],
        opponentArchetype: String = "",
        didMulligan: Bool = false,
        context: MatchContext = .casual,
        keyCardCode: String? = nil,
        notes: String = "",
        playedAt: Date = Date(),
        session: MatchSession? = nil
    ) {
        self.id = UUID()
        self.deck = deck
        self.deckVersionNumber = deckVersionNumber ?? deck?.currentVersionNumber ?? 1
        self.outcomeRawValue = outcome.rawValue
        self.turnOrderRawValue = turnOrder.rawValue
        self.opponentColorRawValues = opponentColors.map(\.rawValue)
        self.opponentArchetype = opponentArchetype
        self.didMulligan = didMulligan
        self.contextRawValue = context.rawValue
        self.keyCardCode = keyCardCode
        self.notes = notes
        self.playedAt = playedAt
        self.session = session
    }

    var outcome: MatchOutcome {
        get { MatchOutcome(rawValue: outcomeRawValue) ?? .win }
        set { outcomeRawValue = newValue.rawValue }
    }

    var turnOrder: TurnOrder {
        get { TurnOrder(rawValue: turnOrderRawValue) ?? .first }
        set { turnOrderRawValue = newValue.rawValue }
    }

    var opponentColors: [GundamColor] {
        get { opponentColorRawValues.compactMap(GundamColor.init(rawValue:)) }
        set { opponentColorRawValues = newValue.map(\.rawValue) }
    }

    var context: MatchContext {
        get { MatchContext(rawValue: contextRawValue) ?? .casual }
        set { contextRawValue = newValue.rawValue }
    }

    var opponentDisplayLabel: String {
        let trimmed = opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines)
        let colorLabel = opponentColors.map(\.rawValue).joined(separator: "/")
        if !trimmed.isEmpty {
            return trimmed
        }
        return colorLabel.isEmpty ? "Unknown Deck" : colorLabel
    }

    var analyticsSnapshot: MatchRecordSnapshot {
        MatchRecordSnapshot(
            id: id,
            deckID: deck?.id,
            deckName: deck?.name ?? "Deleted Deck",
            deckVersionNumber: deckVersionNumber,
            outcome: outcome,
            turnOrder: turnOrder,
            opponentColors: opponentColors,
            opponentArchetype: opponentArchetype,
            didMulligan: didMulligan,
            context: context,
            keyCardCode: keyCardCode,
            playedAt: playedAt
        )
    }
}
