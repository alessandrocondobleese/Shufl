import Foundation
import Observation

nonisolated struct LevelCombatBaseline: Hashable, Sendable, Identifiable {
    let level: Int
    let sampleCount: Int
    let averageAP: Double
    let averageHP: Double
    let averageStatTotal: Double
    let averageEfficiencyPerCost: Double

    var id: Int { level }
}

nonisolated struct FormatCombatBaseline: Hashable, Sendable {
    let byLevel: [Int: LevelCombatBaseline]
    let overallAverageAP: Double
    let overallAverageHP: Double

    static let empty = FormatCombatBaseline(byLevel: [:], overallAverageAP: 0, overallAverageHP: 0)

    static func compute(from cards: [Card]) -> FormatCombatBaseline {
        let units = cards.filter { $0.section == .main && $0.isUnit }
        guard !units.isEmpty else { return .empty }

        let grouped = Dictionary(grouping: units, by: \.level)
        var map: [Int: LevelCombatBaseline] = [:]
        for (level, items) in grouped {
            let count = Double(items.count)
            let avgAP = Double(items.reduce(0) { $0 + $1.ap }) / count
            let avgHP = Double(items.reduce(0) { $0 + $1.hp }) / count
            let avgEff = items.reduce(0.0) { sum, card in
                sum + Double(card.ap + card.hp) / Double(max(card.cost, 1))
            } / count
            map[level] = LevelCombatBaseline(
                level: level,
                sampleCount: items.count,
                averageAP: avgAP,
                averageHP: avgHP,
                averageStatTotal: avgAP + avgHP,
                averageEfficiencyPerCost: avgEff
            )
        }

        let totalCount = Double(units.count)
        let overallAP = Double(units.reduce(0) { $0 + $1.ap }) / totalCount
        let overallHP = Double(units.reduce(0) { $0 + $1.hp }) / totalCount
        return FormatCombatBaseline(byLevel: map, overallAverageAP: overallAP, overallAverageHP: overallHP)
    }
}

@Observable
final class CardCatalog {
    private(set) var cards: [Card] = []
    private(set) var byCode: [String: Card] = [:]
    private(set) var allSets: [String] = []
    private(set) var allTraits: [String] = []
    private(set) var allTriggers: [String] = []
    private(set) var allCosts: [Int] = []
    private(set) var allLevels: [Int] = []
    private(set) var formatCombatBaseline: FormatCombatBaseline = .empty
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
        formatCombatBaseline = FormatCombatBaseline.compute(from: loadedCards)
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
