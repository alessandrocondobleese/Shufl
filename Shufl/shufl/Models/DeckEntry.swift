import Foundation
import SwiftData

@Model
final class DeckEntry {
    var id: UUID = UUID()
    var cardCode: String = ""
    var variantID: String = ""
    var quantity: Int = 1
    var sectionRawValue: String = DeckSection.main.rawValue
    var deck: Deck?

    init(
        cardCode: String = "",
        variantID: String = "",
        quantity: Int = 1,
        section: DeckSection = .main,
        deck: Deck? = nil
    ) {
        self.id = UUID()
        self.cardCode = cardCode
        self.variantID = variantID
        self.quantity = quantity
        self.sectionRawValue = section.rawValue
        self.deck = deck
    }

    var section: DeckSection {
        get { DeckSection(rawValue: sectionRawValue) ?? .main }
        set { sectionRawValue = newValue.rawValue }
    }

    var snapshotEntry: SnapshotCardEntry {
        SnapshotCardEntry(
            cardCode: cardCode,
            variantID: variantID,
            quantity: quantity,
            section: section
        )
    }
}
