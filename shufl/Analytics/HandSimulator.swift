import Foundation
import Observation

nonisolated struct SimulatedCardInstance: Hashable, Sendable, Identifiable {
    let id: UUID
    let card: Card
    let variant: CardVariant

    init(card: Card, variant: CardVariant) {
        self.id = UUID()
        self.card = card
        self.variant = variant
    }
}

nonisolated struct RemainingDrawOdds: Hashable, Sendable, Identifiable {
    let label: String
    let remainingCopies: Int
    let nextDrawProbability: Double

    var id: String { label }
}

@Observable
final class HandSimulator {
    private(set) var hand: [SimulatedCardInstance] = []
    private(set) var shields: [SimulatedCardInstance] = []
    private(set) var library: [SimulatedCardInstance] = []
    private(set) var turnNumber: Int = 0
    private(set) var hasMulliganed: Bool = false
    var goingFirst: Bool = true
    var revealShields: Bool = false

    private var sourceDeck: [SimulatedCardInstance] = []

    var totalDeckCount: Int { sourceDeck.count }
    var canDraw: Bool { !library.isEmpty }
    var canMulligan: Bool { !hasMulliganed && turnNumber == 0 && !hand.isEmpty && sourceDeck.count >= 5 }

    var shieldBurstCount: Int {
        shields.filter { $0.card.hasBurst }.count
    }

    var handLinkedPairs: [(unit: Card, pilot: Card)] {
        let units = hand.map(\.card).filter { $0.isUnit && $0.hasLinkRequirements }
        let pilots = hand.map(\.card).filter(\.isPilot)
        var pairs: [(Card, Card)] = []
        var seen: Set<String> = []
        for unit in units {
            for pilot in pilots where unit.matchesLink(with: pilot) {
                let key = "\(unit.code)-\(pilot.code)"
                if !seen.contains(key) {
                    seen.insert(key)
                    pairs.append((unit, pilot))
                }
            }
        }
        return pairs
    }

    func load(entries: [ResolvedDeckEntry]) {
        let mainEntries = entries.filter { $0.section == .main }
        var instances: [SimulatedCardInstance] = []
        for entry in mainEntries {
            for _ in 0..<max(0, entry.quantity) {
                instances.append(SimulatedCardInstance(card: entry.card, variant: entry.variant))
            }
        }
        sourceDeck = instances
        resetAndDeal()
    }

    func resetAndDeal() {
        var deck = sourceDeck
        deck.shuffle()

        let handCount = min(HypergeometricMath.openingHandSize, deck.count)
        hand = Array(deck.prefix(handCount))
        deck.removeFirst(handCount)

        let shieldCount = min(HypergeometricMath.shieldCount, deck.count)
        shields = Array(deck.prefix(shieldCount))
        deck.removeFirst(shieldCount)

        library = deck
        turnNumber = 0
        hasMulliganed = false
    }

    /// Official Gundam TCG mulligan: return opening 5 to the bottom of the deck (shuffled with library), draw 5 fresh cards, then re-set 6 shields.
    func performMulligan() {
        guard canMulligan else { return }
        var pool = library + shields
        pool.shuffle()
        let returned = hand

        let drawCount = min(HypergeometricMath.openingHandSize, pool.count)
        hand = Array(pool.prefix(drawCount))
        pool.removeFirst(drawCount)

        // Returned opening hand goes to bottom before setting shields from top
        pool.append(contentsOf: returned)

        let shieldCount = min(HypergeometricMath.shieldCount, pool.count)
        shields = Array(pool.prefix(shieldCount))
        pool.removeFirst(shieldCount)

        library = pool
        hasMulliganed = true
    }

    func drawNextCard() {
        guard let next = library.first else { return }
        library.removeFirst()
        hand.append(next)
        turnNumber += 1
    }

    var remainingCategoryOdds: [RemainingDrawOdds] {
        let remaining = library.count
        guard remaining > 0 else { return [] }

        let categories: [(String, (Card) -> Bool)] = [
            ("Unit", { $0.isUnit }),
            ("Pilot", { $0.isPilot }),
            ("Command", { $0.isCommand }),
            ("Base", { $0.isBase }),
            ("Burst", { $0.hasBurst }),
            ("Lv. ≤ 3", { $0.level <= 3 }),
            ("Cost ≤ 2", { $0.cost <= 2 }),
        ]

        return categories.map { label, predicate in
            let hits = library.filter { predicate($0.card) }.count
            return RemainingDrawOdds(
                label: label,
                remainingCopies: hits,
                nextDrawProbability: Double(hits) / Double(remaining)
            )
        }
    }
}
