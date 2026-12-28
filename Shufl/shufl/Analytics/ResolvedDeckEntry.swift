import Foundation

nonisolated struct ResolvedDeckEntry: Hashable, Sendable, Identifiable {
    let id: String
    let card: Card
    let variant: CardVariant
    let quantity: Int
    let section: DeckSection

    var cardCode: String { card.code }
}
