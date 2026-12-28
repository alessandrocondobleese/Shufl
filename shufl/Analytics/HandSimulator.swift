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
    private(set) var playedCards: [SimulatedCardInstance] = []
    private(set) var shields: [SimulatedCardInstance] = []
    private(set) var library: [SimulatedCardInstance] = []
    private(set) var turnNumber: Int = 0
    private(set) var hasMulliganed: Bool = false
    private(set) var spentTurnCost: Int = 0
    var goingFirst: Bool = true
    var revealShields: Bool = false
    var exResourceSpent: Bool = false

    private var sourceDeck: [SimulatedCardInstance] = []
    private var initialDealSnapshot: (hand: [SimulatedCardInstance], shields: [SimulatedCardInstance], library: [SimulatedCardInstance])? = nil

    var totalDeckCount: Int { sourceDeck.count }
    var canDraw: Bool { !library.isEmpty }
    var canMulligan: Bool { !hasMulliganed && turnNumber == 0 && !hand.isEmpty && sourceDeck.count >= 5 }
    var canReplayOpeningHand: Bool { initialDealSnapshot != nil && (turnNumber > 0 || hasMulliganed || !playedCards.isEmpty) }

    /// Simulated resources at the current turn (Turn 0 = opening hand before Turn 1 draw).
    var simulatedResources: Int {
        min(turnNumber, 10)
    }

    var hasSimulatedEXResource: Bool {
        !goingFirst && !exResourceSpent
    }

    var simulatedEffectiveLevel: Int {
        simulatedResources + (hasSimulatedEXResource ? 1 : 0)
    }

    var simulatedSpendableCost: Int {
        max(0, simulatedResources + (hasSimulatedEXResource ? 1 : 0) - spentTurnCost)
    }

    /// Official Gundam TCG playability check:
    /// - During Turn 0 Going 1st (Opening): nothing is playable yet.
    /// - During Turn 0 Going 2nd (Opponent's Turn 1): ONLY `[Action]` Commands are legal with your EX Resource.
    /// - During Your Turn 1+: any card within your current effective Level & spendable Cost.
    func isPlayableNow(_ card: Card) -> Bool {
        if turnNumber == 0 {
            guard !goingFirst, hasSimulatedEXResource, card.isActionPlayable else { return false }
            return card.level <= simulatedEffectiveLevel && card.cost <= simulatedSpendableCost
        }
        return card.level <= simulatedEffectiveLevel && card.cost <= simulatedSpendableCost
    }

    var shieldBurstCount: Int {
        shields.filter { $0.card.hasBurst }.count
    }

    /// Legally computed expected Burst count in the face-down Shields strictly from the unseen pool (library + shields),
    /// never peeking at which specific 6 cards are in Shields.
    var estimatedHiddenShieldBursts: Double {
        let unseen = library + shields
        guard !unseen.isEmpty, !shields.isEmpty else { return 0 }
        let unseenBursts = unseen.filter { $0.card.hasBurst }.count
        return Double(shields.count) * (Double(unseenBursts) / Double(unseen.count))
    }

    var handLinkedCardCodes: Set<String> {
        var codes: Set<String> = []
        for pair in handLinkedPairs {
            codes.insert(pair.unit.code)
            codes.insert(pair.pilot.code)
        }
        return codes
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

    var earliestHandLinkLevel: Int? {
        handLinkedPairs.map { max($0.unit.level, $0.pilot.level) }.min()
    }

    var hasPlayableLinkNow: Bool {
        handLinkedPairs.contains { pair in
            max(pair.unit.level, pair.pilot.level) <= simulatedEffectiveLevel
                && (pair.unit.cost + pair.pilot.cost) <= simulatedSpendableCost
        }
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
        playedCards = []
        turnNumber = 0
        hasMulliganed = false
        exResourceSpent = false
        spentTurnCost = 0
        initialDealSnapshot = (hand: hand, shields: shields, library: library)
    }

    func replayOpeningHand() {
        guard let snap = initialDealSnapshot else { return }
        hand = snap.hand
        shields = snap.shields
        library = snap.library
        playedCards = []
        turnNumber = 0
        hasMulliganed = false
        exResourceSpent = false
        spentTurnCost = 0
    }

    func playCardFromHand(_ instance: SimulatedCardInstance) {
        guard let idx = hand.firstIndex(where: { $0.id == instance.id }) else { return }
        let removed = hand.remove(at: idx)
        playedCards.append(removed)
        if turnNumber > 0 {
            spentTurnCost += max(0, removed.card.cost)
        }
    }

    func returnPlayedCardToHand(_ instance: SimulatedCardInstance) {
        guard let idx = playedCards.firstIndex(where: { $0.id == instance.id }) else { return }
        let card = playedCards.remove(at: idx)
        hand.append(card)
        spentTurnCost = max(0, spentTurnCost - max(0, card.card.cost))
    }

    /// Official Gundam TCG mulligan (CR 6-2-1):
    /// Return opening 5 to the bottom of the deck, draw 5 fresh cards from the remaining top cards,
    /// then SHUFFLE the deck before setting 6 face-down Shields.
    func performMulligan() {
        guard canMulligan else { return }
        let returned = hand
        var pool = library + shields

        if pool.count >= HypergeometricMath.openingHandSize {
            pool.shuffle()
            hand = Array(pool.prefix(HypergeometricMath.openingHandSize))
            pool.removeFirst(HypergeometricMath.openingHandSize)
            pool.append(contentsOf: returned)
            pool.shuffle()
        } else {
            // Partial deck (<10 cards under construction): reshuffle all cards so hand never empties.
            pool.append(contentsOf: returned)
            pool.shuffle()
            let drawCount = min(HypergeometricMath.openingHandSize, pool.count)
            hand = Array(pool.prefix(drawCount))
            pool.removeFirst(drawCount)
        }

        let shieldCount = min(HypergeometricMath.shieldCount, pool.count)
        shields = Array(pool.prefix(shieldCount))
        pool.removeFirst(shieldCount)

        library = pool
        playedCards = []
        hasMulliganed = true
        exResourceSpent = false
        spentTurnCost = 0
    }

    func drawNextCard() {
        guard let next = library.first else { return }
        library.removeFirst()
        hand.append(next)
        turnNumber += 1
        spentTurnCost = 0
    }

    /// Break the top face-down Shield and add it to hand (if Burst pilot/draw) or inspect it.
    @discardableResult
    func breakTopShield() -> SimulatedCardInstance? {
        guard !shields.isEmpty else { return nil }
        let broken = shields.removeFirst()
        hand.append(broken)
        return broken
    }

    /// Next-draw category odds respecting Gundam TCG's hidden-information boundary:
    /// - When Shields are face-down (`revealShields == false`), calculates over the full unseen pool (`library + shields`)
    ///   so it never leaks how many copies are trapped in Shields.
    /// - When the player explicitly turns on `revealShields`, calculates over `library` only.
    var remainingOddsPoolCount: Int {
        revealShields ? library.count : (library.count + shields.count)
    }

    var remainingCategoryOdds: [RemainingDrawOdds] {
        let pool = revealShields ? library : (library + shields)
        let remaining = pool.count
        guard remaining > 0 else { return [] }

        let categories: [(String, (Card) -> Bool)] = [
            ("Unit", { $0.isUnit }),
            ("Pilot", { $0.isPilot }),
            ("Command", { $0.isCommand }),
            ("Base", { $0.isBase }),
            ("Burst", { $0.hasBurst }),
            ("Lv. ≤ 3", { $0.level <= 3 }),
            (String(localized: "Cost ≤ 2"), { $0.cost <= 2 }),
        ]

        return categories.map { label, predicate in
            let hits = pool.filter { predicate($0.card) }.count
            return RemainingDrawOdds(
                label: label,
                remainingCopies: hits,
                nextDrawProbability: Double(hits) / Double(remaining)
            )
        }
    }
}
