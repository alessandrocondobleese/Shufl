import Foundation
import Observation

@Observable
final class LiveMatchEngine {
    // Navigation / Launch handoff
    var pendingDeckID: UUID? = nil
    var shouldSwitchToPlayTab: Bool = false

    // Setup configuration
    var mode: LiveMatchMode = .soloCopilot
    var selectedDeckID: UUID? = nil
    var selectedDeckName: String = ""
    var selectedDeckVersion: Int = 1
    var goingFirst: Bool = true
    var didMulligan: Bool = false
    var timerPreset: RoundTimerPreset = .min30
    var opponentColors: [GundamColor] = []
    var opponentArchetype: String = ""
    var lastHighRoll: HighRollResult? = nil

    // Live match state
    private(set) var isMatchActive: Bool = false
    private(set) var startedAt: Date? = nil
    private(set) var turnNumber: Int = 1
    private(set) var yourBoard: PlayerBoardState = .initial(goingFirst: true)
    private(set) var opponentBoard: PlayerBoardState = .initial(goingFirst: false)
    private(set) var trackedCards: [TrackedCardState] = []
    private(set) var deckBases: [Card] = []

    // Round Timer
    private(set) var remainingSeconds: Int = 30 * 60
    private(set) var elapsedSeconds: Int = 0
    private(set) var isTimerRunning: Bool = false

    // Undo stack
    private var undoStack: [LiveMatchUndoSnapshot] = []
    private let maxUndoCount = 50

    var canUndo: Bool { !undoStack.isEmpty }
    var isTimerEnabled: Bool { timerPreset != .off }
    var isOvertime: Bool { isTimerEnabled && remainingSeconds <= 0 }
    var isLowTime: Bool { isTimerEnabled && remainingSeconds > 0 && remainingSeconds <= 5 * 60 }

    var formattedTimer: String {
        guard isTimerEnabled else {
            return formatClock(elapsedSeconds)
        }
        if remainingSeconds <= 0 {
            return "OT +\(formatClock(abs(remainingSeconds)))"
        }
        return formatClock(remainingSeconds)
    }

    // MARK: - Live Deck Tracker Metrics (Unseen Pool Exchangeability)

    var totalMainCount: Int {
        trackedCards.reduce(0) { $0 + $1.totalCopies }
    }

    var totalSeenCount: Int {
        trackedCards.reduce(0) { $0 + $1.seenCopies }
    }

    var unseenCardCount: Int {
        max(0, totalMainCount - totalSeenCount)
    }

    var remainingBurstCount: Int {
        trackedCards
            .filter { $0.card.hasBurst }
            .reduce(0) { $0 + $1.remainingCopies }
    }

    var pinnedCards: [TrackedCardState] {
        trackedCards.filter(\.isPinned)
    }

    func nextDrawProbability(for tracked: TrackedCardState) -> Double {
        guard unseenCardCount > 0, tracked.remainingCopies > 0 else { return 0 }
        return Double(tracked.remainingCopies) / Double(unseenCardCount)
    }

    var remainingShieldBurstChance: Double {
        guard unseenCardCount > 0, yourBoard.shields > 0, remainingBurstCount > 0 else { return 0 }
        return HypergeometricMath.probabilityAtLeast(
            population: unseenCardCount,
            successes: remainingBurstCount,
            draws: min(yourBoard.shields, unseenCardCount),
            minimum: 1
        )
    }

    var categoryOdds: [LiveCategoryOdds] {
        let unseen = unseenCardCount
        guard unseen > 0 else { return [] }

        let groups: [(String, (Card) -> Bool)] = [
            ("Unit", { $0.isUnit }),
            ("Pilot", { $0.isPilot }),
            ("Blocker", { $0.keywords.contains(where: { $0.name == .blocker }) }),
            ("Burst", { $0.hasBurst }),
            ("Command", { $0.isCommand }),
            ("Base", { $0.isBase }),
        ]

        return groups.compactMap { label, predicate in
            let remaining = trackedCards
                .filter { predicate($0.card) }
                .reduce(0) { $0 + $1.remainingCopies }
            if label == "Blocker" && !trackedCards.contains(where: { predicate($0.card) }) {
                return nil
            }
            return LiveCategoryOdds(
                label: label,
                remainingCopies: remaining,
                nextDrawProbability: Double(remaining) / Double(unseen)
            )
        }
    }

    // MARK: - Launch & Setup

    func requestPlayLive(deckID: UUID) {
        pendingDeckID = deckID
        selectedDeckID = deckID
        shouldSwitchToPlayTab = true
    }

    func rollForTurnOrder() {
        lastHighRoll = HighRollResult(
            yourDie1: Int.random(in: 1...6),
            yourDie2: Int.random(in: 1...6),
            opponentDie1: Int.random(in: 1...6),
            opponentDie2: Int.random(in: 1...6)
        )
    }

    func startMatch(
        deckName: String,
        deckID: UUID?,
        deckVersion: Int,
        entries: [ResolvedDeckEntry]
    ) {
        selectedDeckID = deckID
        selectedDeckName = deckName
        selectedDeckVersion = deckVersion

        // Consolidate alt-art variants by cardCode for clean 1-tap tracking
        var cardMap: [String: (card: Card, variant: CardVariant, count: Int)] = [:]
        for entry in entries where entry.section == .main && entry.quantity > 0 {
            if let existing = cardMap[entry.card.code] {
                cardMap[entry.card.code] = (existing.card, existing.variant, existing.count + entry.quantity)
            } else {
                cardMap[entry.card.code] = (entry.card, entry.variant, entry.quantity)
            }
        }

        trackedCards = cardMap.values
            .map {
                TrackedCardState(
                    card: $0.card,
                    variant: $0.variant,
                    totalCopies: $0.count,
                    seenCopies: 0,
                    isPinned: false
                )
            }
            .sorted {
                if $0.card.primaryType.sortOrder != $1.card.primaryType.sortOrder {
                    return $0.card.primaryType.sortOrder < $1.card.primaryType.sortOrder
                }
                return ($0.card.level, $0.card.cost, $0.card.name) < ($1.card.level, $1.card.cost, $1.card.name)
            }

        deckBases = trackedCards
            .map(\.card)
            .filter(\.isBase)
            .sorted { ($0.level, $0.name) < ($1.level, $1.name) }

        turnNumber = 1
        yourBoard = .initial(goingFirst: goingFirst)
        opponentBoard = .initial(goingFirst: !goingFirst)
        didMulligan = false
        undoStack.removeAll()

        startedAt = Date()
        elapsedSeconds = 0
        remainingSeconds = timerPreset.totalSeconds
        isTimerRunning = true
        isMatchActive = true
    }

    func endAndResetMatch() {
        isMatchActive = false
        isTimerRunning = false
        undoStack.removeAll()
        trackedCards.removeAll()
        deckBases.removeAll()
        startedAt = nil
        lastHighRoll = nil
    }

    // MARK: - Board Mutations (All Undoable)

    func nextTurn() {
        pushUndo()
        turnNumber += 1
        yourBoard.resources = min(PlayerBoardState.maxResources, yourBoard.resources + 1)
        opponentBoard.resources = min(PlayerBoardState.maxResources, opponentBoard.resources + 1)
    }

    func adjustShields(forYou: Bool, delta: Int) {
        pushUndo()
        if forYou {
            yourBoard.shields = max(0, min(PlayerBoardState.maxShields, yourBoard.shields + delta))
        } else {
            opponentBoard.shields = max(0, min(PlayerBoardState.maxShields, opponentBoard.shields + delta))
        }
    }

    func setShields(forYou: Bool, count: Int) {
        pushUndo()
        let clamped = max(0, min(PlayerBoardState.maxShields, count))
        if forYou {
            yourBoard.shields = clamped
        } else {
            opponentBoard.shields = clamped
        }
    }

    func adjustResources(forYou: Bool, delta: Int) {
        pushUndo()
        if forYou {
            yourBoard.resources = max(0, min(PlayerBoardState.maxResources, yourBoard.resources + delta))
        } else {
            opponentBoard.resources = max(0, min(PlayerBoardState.maxResources, opponentBoard.resources + delta))
        }
    }

    func toggleEXResource(forYou: Bool) {
        pushUndo()
        if forYou {
            yourBoard.hasEXResource.toggle()
        } else {
            opponentBoard.hasEXResource.toggle()
        }
    }

    func adjustBaseHP(forYou: Bool, delta: Int) {
        pushUndo()
        if forYou {
            let next = max(0, min(max(yourBoard.baseMaxHP, 10), yourBoard.baseHP + delta))
            yourBoard.baseHP = next
            if next == 0 {
                yourBoard.baseName = nil
            }
        } else {
            let next = max(0, min(max(opponentBoard.baseMaxHP, 10), opponentBoard.baseHP + delta))
            opponentBoard.baseHP = next
            if next == 0 {
                opponentBoard.baseName = nil
            }
        }
    }

    func deployBase(forYou: Bool, name: String, hp: Int) {
        pushUndo()
        let safeHP = max(1, hp)
        if forYou {
            yourBoard.baseName = name
            yourBoard.baseHP = safeHP
            yourBoard.baseMaxHP = safeHP
        } else {
            opponentBoard.baseName = name
            opponentBoard.baseHP = safeHP
            opponentBoard.baseMaxHP = safeHP
        }
    }

    func breakBase(forYou: Bool) {
        pushUndo()
        if forYou {
            yourBoard.baseName = nil
            yourBoard.baseHP = 0
        } else {
            opponentBoard.baseName = nil
            opponentBoard.baseHP = 0
        }
    }

    // MARK: - Live Deck Tracker Mutations

    func markSeen(cardCode: String) {
        guard let idx = trackedCards.firstIndex(where: { $0.card.code == cardCode }),
              trackedCards[idx].remainingCopies > 0
        else { return }
        pushUndo()
        trackedCards[idx].seenCopies += 1
    }

    func restoreCopy(cardCode: String) {
        guard let idx = trackedCards.firstIndex(where: { $0.card.code == cardCode }),
              trackedCards[idx].seenCopies > 0
        else { return }
        pushUndo()
        trackedCards[idx].seenCopies -= 1
    }

    func togglePin(cardCode: String) {
        guard let idx = trackedCards.firstIndex(where: { $0.card.code == cardCode }) else { return }
        trackedCards[idx].isPinned.toggle()
    }

    // MARK: - Undo & Timer

    private func pushUndo() {
        let seenMap = Dictionary(uniqueKeysWithValues: trackedCards.map { ($0.card.code, $0.seenCopies) })
        undoStack.append(
            LiveMatchUndoSnapshot(
                turnNumber: turnNumber,
                yourBoard: yourBoard,
                opponentBoard: opponentBoard,
                seenByCardCode: seenMap
            )
        )
        if undoStack.count > maxUndoCount {
            undoStack.removeFirst()
        }
    }

    func undoLastAction() {
        guard let snapshot = undoStack.popLast() else { return }
        turnNumber = snapshot.turnNumber
        yourBoard = snapshot.yourBoard
        opponentBoard = snapshot.opponentBoard
        for idx in trackedCards.indices {
            let code = trackedCards[idx].card.code
            trackedCards[idx].seenCopies = snapshot.seenByCardCode[code] ?? 0
        }
    }

    func toggleTimer() {
        isTimerRunning.toggle()
    }

    func tickTimer() {
        guard isMatchActive && isTimerRunning else { return }
        elapsedSeconds += 1
        if isTimerEnabled {
            remainingSeconds -= 1
        }
    }

    func adjustTimer(deltaSeconds: Int) {
        guard isTimerEnabled else { return }
        remainingSeconds += deltaSeconds
    }

    var generatedMatchNote: String {
        let mins = max(1, elapsedSeconds / 60)
        return "Turn \(turnNumber) · \(mins)m · Shields \(yourBoard.shields)–\(opponentBoard.shields)"
    }

    private func formatClock(_ totalSeconds: Int) -> String {
        let s = max(0, totalSeconds)
        let mins = s / 60
        let secs = s % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
