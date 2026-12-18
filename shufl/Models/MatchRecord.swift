import Foundation
import SwiftData

@Model
final class MatchRecord {
    var id: UUID = UUID()
    var deckNameSnapshot: String = ""
    var deckVersionNumber: Int = 1
    var outcomeRawValue: String = MatchOutcome.win.rawValue
    var turnOrderRawValue: String = TurnOrder.first.rawValue
    var opponentColorRawValues: [String] = []
    var opponentArchetype: String = ""
    var didMulligan: Bool = false
    var contextRawValue: String = MatchContext.casual.rawValue
    var keyCardCode: String?
    var turnCount: Int?
    var decidingFactorRawValue: String?
    var isRulesDispute: Bool = false
    var rulesDisputeReason: String = ""
    var notes: String = ""
    var playedAt: Date = Date()

    static var rulesDisputePresets: [String] {
        [
            String(localized: "Non-Burst Shield to Hand"),
            String(localized: "Illegal Link / Level"),
            String(localized: "Extra Draw / Resource"),
            String(localized: "Misruled Card Effect"),
            String(localized: "Suspected Cheat"),
        ]
    }

    var deck: Deck?
    var session: MatchSession?

    init(
        deck: Deck? = nil,
        deckNameSnapshot: String? = nil,
        deckVersionNumber: Int? = nil,
        outcome: MatchOutcome = .win,
        turnOrder: TurnOrder = .first,
        opponentColors: [GundamColor] = [],
        opponentArchetype: String = "",
        didMulligan: Bool = false,
        context: MatchContext = .casual,
        keyCardCode: String? = nil,
        turnCount: Int? = nil,
        decidingFactor: MatchDecidingFactor? = nil,
        isRulesDispute: Bool = false,
        rulesDisputeReason: String = "",
        notes: String = "",
        playedAt: Date = Date(),
        session: MatchSession? = nil
    ) {
        self.id = UUID()
        self.deck = deck
        self.deckNameSnapshot = deckNameSnapshot ?? deck?.name ?? ""
        self.deckVersionNumber = deckVersionNumber ?? deck?.currentVersionNumber ?? 1
        self.outcomeRawValue = outcome.rawValue
        self.turnOrderRawValue = turnOrder.rawValue
        self.opponentColorRawValues = opponentColors.map(\.rawValue)
        self.opponentArchetype = opponentArchetype
        self.didMulligan = didMulligan
        self.contextRawValue = context.rawValue
        self.keyCardCode = keyCardCode
        self.turnCount = turnCount
        self.decidingFactorRawValue = decidingFactor?.rawValue
        self.isRulesDispute = isRulesDispute
        self.rulesDisputeReason = rulesDisputeReason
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

    var decidingFactor: MatchDecidingFactor? {
        get { decidingFactorRawValue.flatMap(MatchDecidingFactor.init(rawValue:)) }
        set { decidingFactorRawValue = newValue?.rawValue }
    }

    var resolvedDeckName: String {
        if let name = deck?.name, !name.isEmpty { return name }
        if !deckNameSnapshot.isEmpty { return deckNameSnapshot }
        return String(localized: "Deleted Deck")
    }

    var opponentDisplayLabel: String {
        let trimmed = opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines)
        let colorLabel = opponentColors.map(\.localizedName).joined(separator: "/")
        if !trimmed.isEmpty {
            return trimmed
        }
        return colorLabel.isEmpty ? String(localized: "Unknown Deck") : colorLabel
    }

    var analyticsSnapshot: MatchRecordSnapshot {
        MatchRecordSnapshot(
            id: id,
            deckID: deck?.id,
            deckName: resolvedDeckName,
            deckVersionNumber: deckVersionNumber,
            outcome: outcome,
            turnOrder: turnOrder,
            opponentColors: opponentColors,
            opponentArchetype: opponentArchetype,
            didMulligan: didMulligan,
            context: context,
            keyCardCode: keyCardCode,
            playedAt: playedAt,
            isRulesDispute: isRulesDispute
        )
    }

    static func uniqueArchetypeSuggestions(from records: [MatchRecord], limit: Int = 6) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for record in records {
            let trimmed = record.opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
                if result.count >= limit { break }
            }
        }
        return result
    }
}
