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
    private(set) var activeTurnPlayer: ActiveTurnPlayer = .you
    private(set) var yourBoard: PlayerBoardState = .initial(goingFirst: true)
    private(set) var opponentBoard: PlayerBoardState = .initial(goingFirst: false)
    private(set) var trackedCards: [TrackedCardState] = []
    private(set) var deckBases: [Card] = []

    // Wall-clock anchored Round Timer (immune to tab switches, drift, and backgrounding)
    private(set) var remainingSeconds: Int = 30 * 60
    private(set) var elapsedSeconds: Int = 0
    private(set) var isTimerRunning: Bool = false
    private(set) var overtimeExtraTurn: Int = 0

    @ObservationIgnored private var accumulatedElapsedSeconds: TimeInterval = 0
    @ObservationIgnored private var activeSegmentStartedAt: Date? = nil
    @ObservationIgnored private var timerAdjustmentSeconds: Int = 0

    // Undo stack
    private var undoStack: [LiveMatchUndoSnapshot] = []
    private let maxUndoCount = 50

    var canUndo: Bool { !undoStack.isEmpty }
    var isTimerEnabled: Bool { timerPreset != .off }
    var isOvertime: Bool { isTimerEnabled && remainingSeconds <= 0 }
    var isLowTime: Bool { isTimerEnabled && remainingSeconds > 0 && remainingSeconds <= 5 * 60 }

    var isYourTurn: Bool { activeTurnPlayer == .you }

    var activeTurnLabel: String {
        if isYourTurn {
            return String(localized: "Your T\(turnNumber)")
        } else {
            return String(localized: "Opp T\(turnNumber)")
        }
    }

    var formattedTimer: String {
        guard isTimerEnabled else {
            return formatClock(elapsedSeconds)
        }
        if remainingSeconds <= 0 {
            return String(localized: "OT +\(formatClock(abs(remainingSeconds)))")
        }
        return formatClock(remainingSeconds)
    }

    // MARK: - Live Deck Tracker Metrics (Unseen Pool Exchangeability + Library Guard)

    var totalMainCount: Int {
        trackedCards.reduce(0) { $0 + $1.totalCopies }
    }

    var totalSeenCount: Int {
        trackedCards.reduce(0) { $0 + $1.seenCopies }
    }

    var unseenCardCount: Int {
        max(0, totalMainCount - totalSeenCount)
    }

    /// Cards physically remaining in your Library (excluding face-down Shields).
    var libraryCardCount: Int {
        guard totalMainCount > 0 else { return 0 }
        let effectiveShields = min(yourBoard.shields, totalMainCount)
        return max(0, unseenCardCount - effectiveShields)
    }

    /// True when the user marked more cards seen than possible given remaining face-down Shields.
    var isTrackerDesynced: Bool {
        totalMainCount >= PlayerBoardState.defaultShields && unseenCardCount < yourBoard.shields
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
        guard libraryCardCount > 0, unseenCardCount > 0, tracked.remainingCopies > 0 else { return 0 }
        return Double(tracked.remainingCopies) / Double(unseenCardCount)
    }

    /// Union probability that the very next card drawn is ANY of your pinned outs.
    var anyPinnedNextDrawProbability: Double {
        guard libraryCardCount > 0, unseenCardCount > 0 else { return 0 }
        let pinnedRemaining = pinnedCards.reduce(0) { $0 + $1.remainingCopies }
        guard pinnedRemaining > 0 else { return 0 }
        return min(1.0, Double(pinnedRemaining) / Double(unseenCardCount))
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

    var expectedShieldBurstsRemaining: Double {
        guard unseenCardCount > 0, yourBoard.shields > 0, remainingBurstCount > 0 else { return 0 }
        let effectiveShields = min(yourBoard.shields, unseenCardCount)
        return Double(effectiveShields * remainingBurstCount) / Double(unseenCardCount)
    }

    /// Live Link Outs: whenever you've seen/drawn a Link Unit, surface remaining compatible Pilots in your deck.
    var liveLinkOutHints: [LiveLinkOutHint] {
        guard libraryCardCount > 0 else { return [] }
        let seenLinkUnits = trackedCards.filter { $0.seenCopies > 0 && $0.card.isUnit && $0.card.hasLinkRequirements }
        guard !seenLinkUnits.isEmpty else { return [] }

        let availablePilots = trackedCards.filter { $0.card.isPilot && $0.remainingCopies > 0 }
        var seenPilotCodes: Set<String> = []
        var hints: [LiveLinkOutHint] = []

        for unitItem in seenLinkUnits {
            for pilotItem in availablePilots where unitItem.card.matchesLink(with: pilotItem.card) {
                if seenPilotCodes.insert(pilotItem.card.code).inserted {
                    hints.append(
                        LiveLinkOutHint(
                            unitName: unitItem.card.name,
                            pilot: pilotItem,
                            nextDrawProbability: nextDrawProbability(for: pilotItem)
                        )
                    )
                }
            }
        }
        return hints.sorted { $0.nextDrawProbability > $1.nextDrawProbability }
    }

    var categoryOdds: [LiveCategoryOdds] {
        let unseen = unseenCardCount
        guard libraryCardCount > 0, unseen > 0 else { return [] }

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

    /// Switches to the Play tab; never overwrites `selectedDeckID` if a live match is already active.
    func requestPlayLive(deckID: UUID) {
        if !isMatchActive {
            pendingDeckID = deckID
            selectedDeckID = deckID
        }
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
        activeTurnPlayer = goingFirst ? .you : .opponent
        yourBoard = .initial(goingFirst: goingFirst)
        opponentBoard = .initial(goingFirst: !goingFirst)
        didMulligan = false
        overtimeExtraTurn = 0
        undoStack.removeAll()

        let now = Date()
        startedAt = now
        accumulatedElapsedSeconds = 0
        timerAdjustmentSeconds = 0
        activeSegmentStartedAt = now
        elapsedSeconds = 0
        remainingSeconds = timerPreset.totalSeconds
        isTimerRunning = true
        isMatchActive = true
        persistState()
    }

    func endAndResetMatch(keepOpponentInfo: Bool = false) {
        isMatchActive = false
        isTimerRunning = false
        activeSegmentStartedAt = nil
        accumulatedElapsedSeconds = 0
        timerAdjustmentSeconds = 0
        overtimeExtraTurn = 0
        undoStack.removeAll()
        trackedCards.removeAll()
        deckBases.removeAll()
        startedAt = nil
        lastHighRoll = nil
        if !keepOpponentInfo {
            opponentColors = []
            opponentArchetype = ""
        }
        clearPersistedState()
    }

    // MARK: - Crash / Background Eviction Persistence

    private static let persistedSnapshotKey = "shufl.liveMatch.activeSnapshot.v1"

    func persistState() {
        guard isMatchActive, let startedAt else {
            clearPersistedState()
            return
        }
        let snapshot = LiveMatchPersistedSnapshot(
            mode: mode,
            selectedDeckID: selectedDeckID,
            selectedDeckName: selectedDeckName,
            selectedDeckVersion: selectedDeckVersion,
            goingFirst: goingFirst,
            didMulligan: didMulligan,
            timerPreset: timerPreset,
            opponentColorRawValues: opponentColors.map(\.rawValue),
            opponentArchetype: opponentArchetype,
            startedAt: startedAt,
            turnNumber: turnNumber,
            activeTurnPlayer: activeTurnPlayer,
            yourBoard: yourBoard,
            opponentBoard: opponentBoard,
            trackedCards: trackedCards.map {
                LiveMatchPersistedCard(
                    cardCode: $0.card.code,
                    variantID: $0.variant.id,
                    totalCopies: $0.totalCopies,
                    seenCopies: $0.seenCopies,
                    isPinned: $0.isPinned
                )
            },
            accumulatedElapsedSeconds: accumulatedElapsedSeconds,
            activeSegmentStartedAt: activeSegmentStartedAt,
            timerAdjustmentSeconds: timerAdjustmentSeconds,
            isTimerRunning: isTimerRunning,
            overtimeExtraTurn: overtimeExtraTurn
        )
        if let encoded = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(encoded, forKey: Self.persistedSnapshotKey)
        }
    }

    func clearPersistedState() {
        UserDefaults.standard.removeObject(forKey: Self.persistedSnapshotKey)
    }

    @discardableResult
    func restorePersistedMatchIfNeeded(using catalog: CardCatalog) -> Bool {
        guard !isMatchActive,
              let data = UserDefaults.standard.data(forKey: Self.persistedSnapshotKey),
              let snapshot = try? JSONDecoder().decode(LiveMatchPersistedSnapshot.self, from: data)
        else {
            return false
        }
        // Expire abandoned matches older than 12 hours
        if Date().timeIntervalSince(snapshot.startedAt) > 12 * 3600 {
            clearPersistedState()
            return false
        }

        mode = snapshot.mode
        selectedDeckID = snapshot.selectedDeckID
        selectedDeckName = snapshot.selectedDeckName
        selectedDeckVersion = snapshot.selectedDeckVersion
        goingFirst = snapshot.goingFirst
        didMulligan = snapshot.didMulligan
        timerPreset = snapshot.timerPreset
        opponentColors = snapshot.opponentColorRawValues.compactMap { GundamColor(rawValue: $0) }
        opponentArchetype = snapshot.opponentArchetype
        startedAt = snapshot.startedAt
        turnNumber = snapshot.turnNumber
        activeTurnPlayer = snapshot.activeTurnPlayer
        yourBoard = snapshot.yourBoard
        opponentBoard = snapshot.opponentBoard
        accumulatedElapsedSeconds = snapshot.accumulatedElapsedSeconds
        activeSegmentStartedAt = snapshot.activeSegmentStartedAt
        timerAdjustmentSeconds = snapshot.timerAdjustmentSeconds
        isTimerRunning = snapshot.isTimerRunning
        overtimeExtraTurn = snapshot.overtimeExtraTurn
        undoStack.removeAll()

        trackedCards = snapshot.trackedCards.compactMap { saved in
            guard let card = catalog.card(for: saved.cardCode) else { return nil }
            return TrackedCardState(
                card: card,
                variant: card.variant(for: saved.variantID),
                totalCopies: saved.totalCopies,
                seenCopies: min(saved.seenCopies, saved.totalCopies),
                isPinned: saved.isPinned
            )
        }
        deckBases = trackedCards
            .map(\.card)
            .filter(\.isBase)
            .sorted { ($0.level, $0.name) < ($1.level, $1.name) }

        isMatchActive = true
        reconcileTimer()
        return true
    }

    // MARK: - Alternating Turn & Board Mutations (All Undoable, No-Op Guarded)

    /// Ends the active player's turn and starts the next player's turn:
    /// - Switches active player (`P1 T1 -> P2 T1 -> P1 T2 -> P2 T2...`).
    /// - Adds +1 regular Resource (up to 10) ONLY to the player whose turn is beginning, and untaps all their Resources.
    /// - Advances `turnNumber` whenever control returns to Player 1.
    func endTurn() {
        pushUndo()
        let nextPlayer: ActiveTurnPlayer = (activeTurnPlayer == .you) ? .opponent : .you
        activeTurnPlayer = nextPlayer

        let isPlayer1Starting = (goingFirst && nextPlayer == .you) || (!goingFirst && nextPlayer == .opponent)
        if isPlayer1Starting {
            turnNumber += 1
        }
        if isOvertime {
            overtimeExtraTurn += 1
        }

        if nextPlayer == .you {
            yourBoard.resources = min(PlayerBoardState.maxResources, yourBoard.resources + 1)
            yourBoard.activeResources = yourBoard.resources
        } else {
            opponentBoard.resources = min(PlayerBoardState.maxResources, opponentBoard.resources + 1)
            opponentBoard.activeResources = opponentBoard.resources
        }
    }

    /// Convenience alias for `endTurn()`.
    func nextTurn() {
        endTurn()
    }

    func adjustShields(forYou: Bool, delta: Int) {
        let current = forYou ? yourBoard.shields : opponentBoard.shields
        let updated = max(0, min(PlayerBoardState.maxShields, current + delta))
        guard updated != current else { return }
        pushUndo()
        if forYou {
            yourBoard.shields = updated
        } else {
            opponentBoard.shields = updated
        }
    }

    func setShields(forYou: Bool, count: Int) {
        let clamped = max(0, min(PlayerBoardState.maxShields, count))
        let current = forYou ? yourBoard.shields : opponentBoard.shields
        guard clamped != current else { return }
        pushUndo()
        if forYou {
            yourBoard.shields = clamped
        } else {
            opponentBoard.shields = clamped
        }
    }

    func adjustResources(forYou: Bool, delta: Int) {
        let current = forYou ? yourBoard.resources : opponentBoard.resources
        let updated = max(0, min(PlayerBoardState.maxResources, current + delta))
        guard updated != current else { return }
        pushUndo()
        if forYou {
            yourBoard.resources = updated
            if delta > 0 {
                yourBoard.activeResources = min(updated, yourBoard.activeResources + delta)
            } else {
                yourBoard.activeResources = min(updated, yourBoard.activeResources)
            }
        } else {
            opponentBoard.resources = updated
            if delta > 0 {
                opponentBoard.activeResources = min(updated, opponentBoard.activeResources + delta)
            } else {
                opponentBoard.activeResources = min(updated, opponentBoard.activeResources)
            }
        }
    }

    func adjustActiveResources(forYou: Bool, delta: Int) {
        let board = forYou ? yourBoard : opponentBoard
        let updated = max(0, min(board.resources, board.activeResources + delta))
        guard updated != board.activeResources else { return }
        pushUndo()
        if forYou {
            yourBoard.activeResources = updated
        } else {
            opponentBoard.activeResources = updated
        }
    }

    func adjustEXResources(forYou: Bool, delta: Int) {
        let current = forYou ? yourBoard.exResources : opponentBoard.exResources
        let updated = max(0, min(PlayerBoardState.maxEXResources, current + delta))
        guard updated != current else { return }
        pushUndo()
        if forYou {
            yourBoard.exResources = updated
        } else {
            opponentBoard.exResources = updated
        }
    }

    /// Quick 1-tap toggle: spends 1 EX Resource if available, otherwise adds 1 EX Resource.
    func toggleEXResource(forYou: Bool) {
        let current = forYou ? yourBoard.exResources : opponentBoard.exResources
        adjustEXResources(forYou: forYou, delta: current > 0 ? -1 : 1)
    }

    func adjustBaseHP(forYou: Bool, delta: Int) {
        let current = forYou ? yourBoard.baseHP : opponentBoard.baseHP
        let updated = max(0, current + delta)
        guard updated != current else { return }
        pushUndo()
        if forYou {
            yourBoard.baseHP = updated
            if yourBoard.baseHP == 0 {
                yourBoard.baseName = nil
                yourBoard.baseMaxHP = 0
            } else if yourBoard.baseHP > yourBoard.baseMaxHP {
                yourBoard.baseMaxHP = yourBoard.baseHP
            }
        } else {
            opponentBoard.baseHP = updated
            if opponentBoard.baseHP == 0 {
                opponentBoard.baseName = nil
                opponentBoard.baseMaxHP = 0
            } else if opponentBoard.baseHP > opponentBoard.baseMaxHP {
                opponentBoard.baseMaxHP = opponentBoard.baseHP
            }
        }
    }

    func deployBase(forYou: Bool, name: String, hp: Int, takeShieldToHand: Bool = false) {
        let clampedHP = max(1, hp)
        pushUndo()
        if forYou {
            yourBoard.baseName = name
            yourBoard.baseHP = clampedHP
            yourBoard.baseMaxHP = clampedHP
            if takeShieldToHand && yourBoard.shields > 0 {
                yourBoard.shields -= 1
            }
        } else {
            opponentBoard.baseName = name
            opponentBoard.baseHP = clampedHP
            opponentBoard.baseMaxHP = clampedHP
            if takeShieldToHand && opponentBoard.shields > 0 {
                opponentBoard.shields -= 1
            }
        }
    }

    func breakBase(forYou: Bool) {
        let board = forYou ? yourBoard : opponentBoard
        guard board.baseName != nil || board.baseHP > 0 else { return }
        pushUndo()
        if forYou {
            yourBoard.baseName = nil
            yourBoard.baseHP = 0
            yourBoard.baseMaxHP = 0
        } else {
            opponentBoard.baseName = nil
            opponentBoard.baseHP = 0
            opponentBoard.baseMaxHP = 0
        }
    }

    // MARK: - 1-Tap Live Deck Tracker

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

    func resetSeenForMulligan() {
        let anySeen = trackedCards.contains { $0.seenCopies > 0 }
        if anySeen || !didMulligan {
            pushUndo()
            for i in trackedCards.indices {
                trackedCards[i].seenCopies = 0
            }
            didMulligan = true
        }
    }

    func togglePin(cardCode: String) {
        guard let idx = trackedCards.firstIndex(where: { $0.card.code == cardCode }) else { return }
        trackedCards[idx].isPinned.toggle()
        persistState()
    }

    func undoLastAction() {
        guard let snapshot = undoStack.popLast() else { return }
        turnNumber = snapshot.turnNumber
        activeTurnPlayer = snapshot.activeTurnPlayer
        yourBoard = snapshot.yourBoard
        opponentBoard = snapshot.opponentBoard
        didMulligan = snapshot.didMulligan
        overtimeExtraTurn = snapshot.overtimeExtraTurn
        for i in trackedCards.indices {
            let code = trackedCards[i].card.code
            trackedCards[i].seenCopies = snapshot.seenByCardCode[code] ?? 0
        }
        persistState()
    }

    private func pushUndo() {
        let seenMap = Dictionary(uniqueKeysWithValues: trackedCards.map { ($0.card.code, $0.seenCopies) })
        let snapshot = LiveMatchUndoSnapshot(
            turnNumber: turnNumber,
            activeTurnPlayer: activeTurnPlayer,
            yourBoard: yourBoard,
            opponentBoard: opponentBoard,
            seenByCardCode: seenMap,
            didMulligan: didMulligan,
            overtimeExtraTurn: overtimeExtraTurn
        )
        undoStack.append(snapshot)
        if undoStack.count > maxUndoCount {
            undoStack.removeFirst(undoStack.count - maxUndoCount)
        }
        // Persist on next MainActor turn immediately after the caller's board/tracker mutation finishes
        Task { [weak self] in
            self?.persistState()
        }
    }

    // MARK: - Wall-Clock Timer

    func toggleTimer(now: Date = Date()) {
        guard isMatchActive else { return }
        if isTimerRunning {
            if let start = activeSegmentStartedAt {
                accumulatedElapsedSeconds += max(0, now.timeIntervalSince(start))
            }
            activeSegmentStartedAt = nil
            isTimerRunning = false
        } else {
            activeSegmentStartedAt = now
            isTimerRunning = true
        }
        reconcileTimer(now: now)
        persistState()
    }

    func reconcileTimer(now: Date = Date()) {
        guard isMatchActive else { return }
        let liveSegment: TimeInterval
        if isTimerRunning, let start = activeSegmentStartedAt {
            liveSegment = max(0, now.timeIntervalSince(start))
        } else {
            liveSegment = 0
        }
        let nextElapsed = max(0, Int((accumulatedElapsedSeconds + liveSegment).rounded(.down)))
        if elapsedSeconds != nextElapsed {
            elapsedSeconds = nextElapsed
        }
        if isTimerEnabled {
            let nextRemaining = timerPreset.totalSeconds + timerAdjustmentSeconds - nextElapsed
            if remainingSeconds != nextRemaining {
                remainingSeconds = nextRemaining
            }
        }
    }

    /// Backwards-compatible tick trigger for tests and 1-second timer loops.
    func tickTimer(now: Date = Date()) {
        guard isMatchActive, isTimerRunning else { return }
        reconcileTimer(now: now)
    }

    func adjustTimer(deltaSeconds: Int, now: Date = Date()) {
        guard isTimerEnabled else { return }
        timerAdjustmentSeconds += deltaSeconds
        reconcileTimer(now: now)
        if remainingSeconds > 0 {
            overtimeExtraTurn = 0
        }
        persistState()
    }

    var generatedMatchNote: String {
        let orderLabel = goingFirst ? String(localized: "1st") : String(localized: "2nd")
        let baseSuffix = yourBoard.hasActiveBase ? " + Base" : ""
        let oppBaseSuffix = opponentBoard.hasActiveBase ? " + Base" : ""
        return String(localized: "Live match (\(mode.displayName), \(orderLabel)) · T\(turnNumber) · Shields \(yourBoard.shields)\(baseSuffix)–\(opponentBoard.shields)\(oppBaseSuffix)")
    }

    private func formatClock(_ totalSeconds: Int) -> String {
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
