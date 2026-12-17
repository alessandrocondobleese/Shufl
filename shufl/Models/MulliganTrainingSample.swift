import Foundation
import SwiftData

@Model
final class MulliganTrainingSample {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var keptHand: Bool = true
    var goingFirst: Bool = true
    var sourceRawValue: String = MulliganTrainingSource.playerStyle.rawValue
    var featureValues: [Double] = []
    var featureSchemaVersion: Int = HandFeatureVector.schemaVersion
    var handCardCodes: [String] = []
    var deckVersionNumber: Int = 0
    var deckSpeedRawValue: String = DeckSpeedProfile.midrange.rawValue

    var deck: Deck?

    init(
        deck: Deck? = nil,
        keptHand: Bool,
        goingFirst: Bool,
        source: MulliganTrainingSource,
        featureValues: [Double],
        handCardCodes: [String] = [],
        deckVersionNumber: Int = 0,
        deckSpeed: DeckSpeedProfile = .midrange,
        createdAt: Date = Date()
    ) {
        self.id = UUID()
        self.createdAt = createdAt
        self.keptHand = keptHand
        self.goingFirst = goingFirst
        self.sourceRawValue = source.rawValue
        self.featureValues = featureValues
        self.featureSchemaVersion = HandFeatureVector.schemaVersion
        self.handCardCodes = handCardCodes
        self.deckVersionNumber = deckVersionNumber
        self.deckSpeedRawValue = deckSpeed.rawValue
        self.deck = deck
    }

    var source: MulliganTrainingSource {
        get { MulliganTrainingSource(rawValue: sourceRawValue) ?? .playerStyle }
        set { sourceRawValue = newValue.rawValue }
    }

    var deckSpeed: DeckSpeedProfile {
        DeckSpeedProfile(rawValue: deckSpeedRawValue) ?? .midrange
    }

    var snapshot: PersonalTrainingSampleSnapshot {
        PersonalTrainingSampleSnapshot(
            deckID: deck?.id,
            keptHand: keptHand,
            features: featureValues,
            source: source,
            schemaVersion: featureSchemaVersion,
            deckVersionNumber: deckVersionNumber,
            deckSpeed: deckSpeed,
            createdAt: createdAt
        )
    }
}
