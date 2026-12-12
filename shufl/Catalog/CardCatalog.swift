import Foundation
import Observation

@Observable
final class CardCatalog {
    private(set) var cards: [Card] = []
    private(set) var byCode: [String: Card] = [:]
    private(set) var allSets: [String] = []
    private(set) var allTraits: [String] = []
    private(set) var allTriggers: [String] = []
    private(set) var allCosts: [Int] = []
    private(set) var allLevels: [Int] = []
    private(set) var loadError: String?

    @ObservationIgnored
    private var searchIndex: [String: String] = [:]

    init(bundle: Bundle = .main) {
        load(from: bundle)
    }

    init(cards: [Card]) {
        index(cards)
    }

    func load(from bundle: Bundle) {
        guard let url = bundle.url(forResource: "catalog", withExtension: "json") else {
            loadError = "Missing bundled catalog.json"
            return
        }
        do {
            let data = try Data(contentsOf: url)
            let document = try JSONDecoder().decode(CatalogDocument.self, from: data)
            index(document.cards)
            loadError = nil
        } catch {
            loadError = "Failed to decode catalog.json: \(error.localizedDescription)"
        }
    }

    private func index(_ loadedCards: [Card]) {
        cards = loadedCards
        byCode = Dictionary(uniqueKeysWithValues: loadedCards.map { ($0.code, $0) })
        allSets = Array(Set(loadedCards.map(\.setCode))).sorted()
        allTraits = Array(Set(loadedCards.flatMap(\.traits))).sorted()
        allTriggers = Array(Set(loadedCards.flatMap(\.triggers))).sorted()
        allCosts = Array(Set(loadedCards.map(\.cost))).sorted()
        allLevels = Array(Set(loadedCards.map(\.level))).sorted()
        searchIndex = Dictionary(uniqueKeysWithValues: loadedCards.map { card in
            var parts: [String] = [card.name, card.code]
            if let pilot = card.pilotName { parts.append(pilot) }
            parts.append(contentsOf: card.traits)
            parts.append(contentsOf: card.link.pilots)
            parts.append(contentsOf: card.link.traits)
            parts.append(contentsOf: card.effects.map(\.description))
            return (card.code, parts.joined(separator: " ").lowercased())
        })
    }

    func card(for code: String) -> Card? {
        byCode[code]
    }

    func filtered(with filter: CardFilter) -> [Card] {
        filter.apply(to: cards, searchIndex: searchIndex)
    }

    func cards(in section: DeckSection) -> [Card] {
        cards.filter { $0.section == section }
    }

    func tokenCards(for codes: [String]) -> [Card] {
        codes.compactMap { byCode[$0] }
    }
}
