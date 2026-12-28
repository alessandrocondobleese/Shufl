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
            let avgCost = Double(items.reduce(0) { $0 + max($1.cost, 1) }) / count
            let ratioOfMeansEff = (avgAP + avgHP) / max(avgCost, 1.0)
            map[level] = LevelCombatBaseline(
                level: level,
                sampleCount: items.count,
                averageAP: avgAP,
                averageHP: avgHP,
                averageStatTotal: avgAP + avgHP,
                averageEfficiencyPerCost: ratioOfMeansEff
            )
        }

        let totalCount = Double(units.count)
        let overallAP = Double(units.reduce(0) { $0 + $1.ap }) / totalCount
        let overallHP = Double(units.reduce(0) { $0 + $1.hp }) / totalCount
        return FormatCombatBaseline(byLevel: map, overallAverageAP: overallAP, overallAverageHP: overallHP)
    }
}

nonisolated struct IndexedCatalogSnapshot: Sendable {
    let cards: [Card]
    let byCode: [String: Card]
    let allSets: [String]
    let allTraits: [String]
    let traitsByFrequency: [String]
    let allTriggers: [String]
    let allCosts: [Int]
    let allLevels: [Int]
    let formatCombatBaseline: FormatCombatBaseline
    let searchIndex: [String: String]

    static func build(from loadedCards: [Card]) -> IndexedCatalogSnapshot {
        let byCode = Dictionary(loadedCards.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        let allSets = Array(Set(loadedCards.map(\.setCode))).sorted()
        var traitFreq: [String: Int] = [:]
        for card in loadedCards {
            for tr in card.traits {
                traitFreq[tr, default: 0] += 1
            }
        }
        let allTraits = traitFreq.keys.sorted()
        let traitsByFrequency = traitFreq.keys.sorted { lhs, rhs in
            let lCount = traitFreq[lhs] ?? 0
            let rCount = traitFreq[rhs] ?? 0
            if lCount != rCount { return lCount > rCount }
            return lhs < rhs
        }
        let allTriggers = Array(Set(loadedCards.flatMap(\.triggers))).sorted()
        let allCosts = Array(Set(loadedCards.map(\.cost))).sorted()
        let allLevels = Array(Set(loadedCards.map(\.level))).sorted()
        let formatCombatBaseline = FormatCombatBaseline.compute(from: loadedCards)
        let searchIndex = Dictionary(
            loadedCards.map { card in
                var parts: [String] = [card.name, card.code]
                if let pilot = card.pilotName { parts.append(pilot) }
                parts.append(contentsOf: card.traits)
                parts.append(contentsOf: card.link.pilots)
                parts.append(contentsOf: card.link.traits)
                parts.append(contentsOf: card.effects.map(\.description))
                return (card.code, parts.joined(separator: " ").lowercased())
            },
            uniquingKeysWith: { first, _ in first }
        )

        return IndexedCatalogSnapshot(
            cards: loadedCards,
            byCode: byCode,
            allSets: allSets,
            allTraits: allTraits,
            traitsByFrequency: traitsByFrequency,
            allTriggers: allTriggers,
            allCosts: allCosts,
            allLevels: allLevels,
            formatCombatBaseline: formatCombatBaseline,
            searchIndex: searchIndex
        )
    }
}

@Observable
final class CardCatalog {
    private(set) var cards: [Card] = []
    private(set) var byCode: [String: Card] = [:]
    private(set) var allSets: [String] = []
    private(set) var allTraits: [String] = []
    private(set) var traitsByFrequency: [String] = []
    private(set) var allTriggers: [String] = []
    private(set) var allCosts: [Int] = []
    private(set) var allLevels: [Int] = []
    private(set) var formatCombatBaseline: FormatCombatBaseline = .empty
    private(set) var isLoaded: Bool = false
    private(set) var loadError: String?

    @ObservationIgnored
    private var searchIndex: [String: String] = [:]

    init(bundle: Bundle = .main, deferred: Bool = false) {
        if !deferred {
            load(from: bundle)
        }
    }

    init(cards: [Card]) {
        applySnapshot(IndexedCatalogSnapshot.build(from: cards))
    }

    func load(from bundle: Bundle) {
        guard let url = bundle.url(forResource: "catalog", withExtension: "json") else {
            loadError = String(localized: "Card catalog file is missing from the app bundle.")
            return
        }
        do {
            let data = try Data(contentsOf: url)
            let document = try JSONDecoder().decode(CatalogDocument.self, from: data)
            applySnapshot(IndexedCatalogSnapshot.build(from: document.cards))
            loadError = nil
        } catch {
            loadError = String(localized: "Could not read the card catalog: \(error.localizedDescription)")
        }
    }

    func loadAsync(from bundle: Bundle = .main) async {
        guard !isLoaded else { return }
        guard let url = bundle.url(forResource: "catalog", withExtension: "json") else {
            loadError = String(localized: "Card catalog file is missing from the app bundle.")
            return
        }
        do {
            let snapshot = try await Self.decodeAndIndexOffMain(url: url)
            applySnapshot(snapshot)
            loadError = nil
        } catch {
            loadError = String(localized: "Could not read the card catalog: \(error.localizedDescription)")
        }
    }

    @concurrent
    private static func decodeAndIndexOffMain(url: URL) async throws -> IndexedCatalogSnapshot {
        let data = try Data(contentsOf: url)
        let document = try JSONDecoder().decode(CatalogDocument.self, from: data)
        return IndexedCatalogSnapshot.build(from: document.cards)
    }

    private func applySnapshot(_ snapshot: IndexedCatalogSnapshot) {
        cards = snapshot.cards
        byCode = snapshot.byCode
        allSets = snapshot.allSets
        allTraits = snapshot.allTraits
        traitsByFrequency = snapshot.traitsByFrequency
        allTriggers = snapshot.allTriggers
        allCosts = snapshot.allCosts
        allLevels = snapshot.allLevels
        formatCombatBaseline = snapshot.formatCombatBaseline
        searchIndex = snapshot.searchIndex
        isLoaded = true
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

    /// Reverse Link Lookup: find all Main Deck Units that can Link with a given Pilot / Dual Pilot-Command.
    func compatibleLinkUnits(for pilotCard: Card) -> [Card] {
        guard pilotCard.isPilot else { return [] }
        return cards
            .filter { $0.section == .main && $0.hasLinkRequirements && $0.matchesLink(with: pilotCard) }
            .sorted { ($0.level, $0.cost, $0.name) < ($1.level, $1.cost, $1.name) }
    }
}
