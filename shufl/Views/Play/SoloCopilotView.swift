import SwiftUI

struct SoloCopilotView: View {
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onEndMatch: () -> Void
    var onLeaveLive: (() -> Void)? = nil

    enum TrackerFilter: String, CaseIterable, Identifiable {
        case remaining = "In Deck"
        case all = "All"
        case pinned = "Watched"

        var id: String { rawValue }

        var localizedName: String {
            switch self {
            case .remaining: String(localized: "In Deck")
            case .all: String(localized: "All")
            case .pinned: String(localized: "Watched")
            }
        }
    }

    @State private var trackerFilter: TrackerFilter = .remaining
    @State private var searchText: String = ""
    @State private var detailCard: Card? = nil
    @State private var hapticCounter = 0
    @State private var heavyHapticCounter = 0
    @State private var warningHapticCounter = 0
    @State private var pendingDeployBase: Card? = nil
    @State private var lastMarkedToast: String? = nil
    @State private var lastMarkedCardCode: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil
    @State private var isTableSafeMode = false

    private var filteredTrackedCards: [TrackedCardState] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return liveMatch.trackedCards.filter { item in
            switch trackerFilter {
            case .remaining:
                if item.isDepleted { return false }
            case .all:
                break
            case .pinned:
                if !item.isPinned { return false }
            }
            if !needle.isEmpty {
                let matchesName = item.card.name.lowercased().contains(needle)
                let matchesCode = item.card.code.lowercased().contains(needle)
                if !(matchesName || matchesCode) { return false }
            }
            return true
        }
    }

    private var groupedTrackedCards: [(type: CardType, items: [TrackedCardState])] {
        let grouped = Dictionary(grouping: filteredTrackedCards) { $0.card.primaryType }
        return CardType.mainDeckTypes.compactMap { type in
            guard let items = grouped[type], !items.isEmpty else { return nil }
            return (type, items)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlBar

            if horizontalSizeClass == .regular && !isTableSafeMode {
                HStack(spacing: 0) {
                    boardControlsPane
                        .frame(maxWidth: 420)
                    Divider()
                    liveDeckTrackerPane
                }
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        opponentStrip
                        yourBoardCard
                        if !isTableSafeMode {
                            liveDeckTrackerSection
                        } else {
                            tableSafeCollapsedBanner
                        }
                    }
                    .padding()
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = lastMarkedToast {
                HStack(spacing: 10) {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Button("Undo") {
                        liveMatch.undoLastAction()
                        toastTask?.cancel()
                        withReducedMotionAwareAnimation(reduceMotion) {
                            lastMarkedToast = nil
                            lastMarkedCardCode = nil
                        }
                        hapticCounter += 1
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: Capsule())
                .padding(.bottom, 12)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationBarHidden(true)
        .sensoryFeedback(.impact(weight: .light), trigger: hapticCounter)
        .sensoryFeedback(.impact(weight: .medium), trigger: heavyHapticCounter)
        .sensoryFeedback(.warning, trigger: warningHapticCounter)
        .onChange(of: liveMatch.isOvertime) {
            if liveMatch.isOvertime { warningHapticCounter += 1 }
        }
        .onChange(of: liveMatch.yourBoard.shields) {
            if liveMatch.yourBoard.shields == 0 { warningHapticCounter += 1 }
        }
        .onChange(of: liveMatch.opponentBoard.shields) {
            if liveMatch.opponentBoard.shields == 0 { warningHapticCounter += 1 }
        }
        .sheet(item: $detailCard) { card in
            CardDetailSheet(card: card)
        }
        .confirmationDialog(
            "Deploy \(pendingDeployBase?.name ?? "Base")?",
            isPresented: Binding(
                get: { pendingDeployBase != nil },
                set: { if !$0 { pendingDeployBase = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let base = pendingDeployBase {
                Button("Deploy & Add 1 Shield to Hand") {
                    liveMatch.deployBase(forYou: true, name: base.name, hp: max(base.hp, 1), takeShieldToHand: true)
                    pendingDeployBase = nil
                    hapticCounter += 1
                }
                Button("Deploy Only (Keep Shields)") {
                    liveMatch.deployBase(forYou: true, name: base.name, hp: max(base.hp, 1), takeShieldToHand: false)
                    pendingDeployBase = nil
                    hapticCounter += 1
                }
            }
            Button("Cancel", role: .cancel) { pendingDeployBase = nil }
        } message: {
            Text("Main Deck Bases normally add 1 of your Shields to your hand when deployed.")
        }
    }

    private var boardControlsPane: some View {
        ScrollView {
            VStack(spacing: 16) {
                opponentStrip
                yourBoardCard
            }
            .padding()
        }
    }

    // MARK: - Top Bar

    private var topControlBar: some View {
        HStack(spacing: 8) {
            if let onLeaveLive {
                Button {
                    onLeaveLive()
                } label: {
                    Label("Decks", systemImage: "chevron.left")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .foregroundStyle(.secondary)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Switch to Decks tab while keeping match live")
            }

            HStack(spacing: 4) {
                Text(liveMatch.activeTurnLabel)
                if liveMatch.isOvertime {
                    Text("· Extra T\(liveMatch.overtimeExtraTurn)")
                        .foregroundStyle(.red)
                }
            }
            .font(.caption.weight(.bold).monospacedDigit())
            .accessibleNumericTransition()
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background((liveMatch.isYourTurn ? Color.blue : Color.red).opacity(0.16), in: Capsule())
            .foregroundStyle(liveMatch.isYourTurn ? Color.blue : Color.red)

            Button {
                liveMatch.toggleTimer()
                hapticCounter += 1
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: liveMatch.isTimerRunning ? "pause.fill" : "play.fill")
                        .font(.caption2)
                    Text(liveMatch.formattedTimer)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .accessibleNumericTransition()
                    if liveMatch.isOvertime {
                        Text("· Tiebreak \(liveMatch.yourBoard.shieldAndBaseCount)–\(liveMatch.opponentBoard.shieldAndBaseCount)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .foregroundStyle(timerTint)
                .background(timerTint.opacity(0.13), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(liveMatch.isTimerRunning ? "Pause round timer" : "Resume round timer")

            Menu {
                Toggle("Table-Safe Mode (Hide Tracker)", isOn: $isTableSafeMode)
                if liveMatch.isTimerEnabled {
                    Divider()
                    Button("Timer +1 min") { liveMatch.adjustTimer(deltaSeconds: 60) }
                    Button("Timer +5 min") { liveMatch.adjustTimer(deltaSeconds: 300) }
                    Button("Timer -1 min") { liveMatch.adjustTimer(deltaSeconds: -60) }
                }
            } label: {
                Image(systemName: isTableSafeMode ? "eye.slash.circle.fill" : "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(isTableSafeMode ? Color.orange : Color.secondary)
                    .frame(minWidth: 34, minHeight: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Match options and timer")

            Spacer(minLength: 4)

            Button {
                liveMatch.undoLastAction()
                hapticCounter += 1
            } label: {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title3)
                    .frame(minWidth: 36, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(liveMatch.canUndo ? Color.primary : Color.secondary.opacity(0.3))
            .disabled(!liveMatch.canUndo)
            .accessibilityLabel("Undo last action")

            Button("Finish") {
                onEndMatch()
            }
            .font(.caption.weight(.bold))
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(.bar)
    }

    private var timerTint: Color {
        if liveMatch.isOvertime { return .red }
        if liveMatch.isLowTime { return .orange }
        return .primary
    }

    // MARK: - Opponent Summary Strip

    private var opponentStrip: some View {
        let opp = liveMatch.opponentBoard
        let oppTitle = liveMatch.opponentArchetype.isEmpty ? String(localized: "Opponent") : liveMatch.opponentArchetype

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    ForEach(liveMatch.opponentColors) { color in
                        ColorPip(color: color, size: 10)
                    }
                    Text(oppTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if !liveMatch.isYourTurn {
                        Text("TURN")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.18), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }
                Spacer()
                Text("Lv.\(opp.effectiveLevel) · Active \(opp.activeResources)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    compactCounterBox(
                        title: "Shields",
                        value: "\(opp.shields)",
                        tint: .red,
                        minusLabel: "Decrease opponent shields",
                        plusLabel: "Increase opponent shields",
                        onMinus: { liveMatch.adjustShields(forYou: false, delta: -1); hapticCounter += 1 },
                        onPlus: { liveMatch.adjustShields(forYou: false, delta: 1); hapticCounter += 1 }
                    )

                    // Opponent Base with full preset menu
                    VStack(spacing: 4) {
                        Menu {
                            Button("EX Base (3 HP)") {
                                liveMatch.deployBase(forYou: false, name: PlayerBoardState.exBaseName, hp: 3)
                                hapticCounter += 1
                            }
                            ForEach([2, 4, 5, 6, 7], id: \.self) { hp in
                                Button("Base (\(hp) HP · −1 Shield)") {
                                    liveMatch.deployBase(forYou: false, name: "Base", hp: hp, takeShieldToHand: true)
                                    hapticCounter += 1
                                }
                            }
                            Menu("Deploy Keeping Shields") {
                                ForEach([2, 4, 5, 6, 7], id: \.self) { hp in
                                    Button("Base (\(hp) HP)") {
                                        liveMatch.deployBase(forYou: false, name: "Base", hp: hp, takeShieldToHand: false)
                                        hapticCounter += 1
                                    }
                                }
                            }
                            Divider()
                            Button("No Base (Broken)", role: .destructive) {
                                liveMatch.breakBase(forYou: false)
                                heavyHapticCounter += 1
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(opp.baseName ?? String(localized: "No Base"))
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                            }
                            .foregroundStyle(.teal)
                        }

                        HStack(spacing: 6) {
                            Button {
                                liveMatch.adjustBaseHP(forYou: false, delta: -1)
                                hapticCounter += 1
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title3)
                                    .frame(width: 40, height: 40)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Decrease opponent Base HP")

                            Text(opp.hasActiveBase ? "\(opp.baseHP) HP" : "0 HP")
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .contentTransition(.numericText())
                                .foregroundStyle(.teal)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(minWidth: 34)
                                .layoutPriority(1)

                            Button {
                                if opp.hasActiveBase {
                                    liveMatch.adjustBaseHP(forYou: false, delta: 1)
                                } else {
                                    liveMatch.deployBase(forYou: false, name: PlayerBoardState.exBaseName, hp: 3)
                                }
                                hapticCounter += 1
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3)
                                    .frame(width: 40, height: 40)
                                    .foregroundStyle(.teal)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Increase opponent Base HP")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 6)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                HStack(spacing: 8) {
                    compactCounterBox(
                        title: "Resources",
                        value: "\(opp.resources)",
                        tint: .green,
                        minusLabel: "Decrease opponent resources",
                        plusLabel: "Increase opponent resources",
                        onMinus: { liveMatch.adjustResources(forYou: false, delta: -1); hapticCounter += 1 },
                        onPlus: { liveMatch.adjustResources(forYou: false, delta: 1); hapticCounter += 1 }
                    )

                    compactCounterBox(
                        title: "EX (0–5)",
                        value: "\(opp.exResources)",
                        tint: .orange,
                        minusLabel: "Decrease opponent EX resources",
                        plusLabel: "Increase opponent EX resources",
                        onMinus: { liveMatch.adjustEXResources(forYou: false, delta: -1); hapticCounter += 1 },
                        onPlus: { liveMatch.adjustEXResources(forYou: false, delta: 1); hapticCounter += 1 }
                    )
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func compactCounterBox(
        title: LocalizedStringKey,
        value: String,
        tint: Color,
        minusLabel: LocalizedStringKey,
        plusLabel: LocalizedStringKey,
        onMinus: @escaping () -> Void,
        onPlus: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(spacing: 4) {
                Button(action: onMinus) {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(minusLabel)

                Text(value)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(minWidth: 28)
                    .layoutPriority(1)

                Button(action: onPlus) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .frame(width: 40, height: 40)
                        .foregroundStyle(tint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(plusLabel)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Your Board Card

    private var yourBoardCard: some View {
        let board = liveMatch.yourBoard

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(liveMatch.selectedDeckName.isEmpty ? String(localized: "Your Board") : liveMatch.selectedDeckName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(liveMatch.goingFirst ? "Going 1st" : "Going 2nd (EX)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 5) {
                    Text("Lv.\(board.effectiveLevel) · \(board.activeResources) Active\(board.hasEXResource ? " +\(board.exResources) EX" : "")")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .accessibleNumericTransition()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(Color.accentColor, in: Capsule())

                    InfoPopoverButton(
                        title: "Level, Resources & EX",
                        message: "Level = Total Resources + EX Resources. EX Resources (0–5) are single-use tokens that add +1 Level and +1 Cost until spent. EX Base starts at 3 HP and blocks damage before your 6 Shields."
                    )
                }
            }

            // Interactive 6-Shield Pips (+ extra 7–8 Shields support)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Shields (\(board.shields))", systemImage: "shield.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if board.shields > 0 && liveMatch.unseenCardCount > 0 {
                        Text("Burst: \(liveMatch.remainingShieldBurstChance.percentFormatted) (~\(String(format: "%.1f", liveMatch.expectedShieldBurstsRemaining)))")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.pink)
                    }
                }

                HStack(spacing: 6) {
                    ForEach(1...6, id: \.self) { idx in
                        let isIntact = idx <= board.shields
                        Button {
                            if idx == board.shields {
                                liveMatch.setShields(forYou: true, count: idx - 1)
                            } else {
                                liveMatch.setShields(forYou: true, count: idx)
                            }
                            hapticCounter += 1
                        } label: {
                            Image(systemName: isIntact ? "shield.fill" : "shield")
                                .font(.title3)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .foregroundStyle(isIntact ? Color.blue : Color.secondary.opacity(0.35))
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isIntact ? Color.blue.opacity(0.14) : Color.secondary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Your Shield \(idx)")
                        .accessibilityValue(isIntact ? "Intact" : "Broken")
                    }

                    if board.shields > 6 {
                        Button {
                            liveMatch.adjustShields(forYou: true, delta: -1)
                            hapticCounter += 1
                        } label: {
                            Text("+\(board.shields - 6)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .frame(minWidth: 32, minHeight: 40)
                                .foregroundStyle(.white)
                                .background(Color.blue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove 1 extra Shield")
                    }

                    if board.shields >= 6 && board.shields < PlayerBoardState.maxShields {
                        Button {
                            liveMatch.adjustShields(forYou: true, delta: 1)
                            hapticCounter += 1
                        } label: {
                            Image(systemName: "plus")
                                .font(.caption.weight(.bold))
                                .frame(width: 32, height: 40)
                                .foregroundStyle(Color.blue)
                                .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add 1 extra Shield (up to 8)")
                    }
                }
            }

            // Base HP & Deploy Base Menu + Quick Damage Chips
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Base")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Menu {
                            Button("EX Base (3 HP)") {
                                liveMatch.deployBase(forYou: true, name: PlayerBoardState.exBaseName, hp: PlayerBoardState.exBaseHP)
                                hapticCounter += 1
                            }
                            if !liveMatch.deckBases.isEmpty {
                                Divider()
                                ForEach(liveMatch.deckBases) { base in
                                    Button("\(base.name) (\(base.hp) HP)") {
                                        if liveMatch.yourBoard.shields > 0 {
                                            pendingDeployBase = base
                                        } else {
                                            liveMatch.deployBase(forYou: true, name: base.name, hp: max(base.hp, 1))
                                            hapticCounter += 1
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button("No Base (Broken)", role: .destructive) {
                                liveMatch.breakBase(forYou: true)
                                hapticCounter += 1
                            }
                        } label: {
                            CompactMenuButtonLabel(
                                title: board.baseName ?? String(localized: "No Base"),
                                tint: board.hasActiveBase ? .teal : .secondary
                            )
                        }
                    }

                    Spacer()

                    HStack(spacing: 8) {
                        Button {
                            liveMatch.adjustBaseHP(forYou: true, delta: -1)
                            hapticCounter += 1
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.title2)
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(board.baseHP > 0 ? Color.red : Color.secondary.opacity(0.25))
                        .disabled(board.baseHP == 0)
                        .accessibilityLabel("Decrease your Base HP by 1")

                        Text(board.hasActiveBase ? "\(board.baseHP) HP" : "0 HP")
                            .font(.headline.monospacedDigit())
                            .accessibleNumericTransition()
                            .frame(minWidth: 46)

                        Button {
                            if board.hasActiveBase {
                                liveMatch.adjustBaseHP(forYou: true, delta: 1)
                            } else {
                                liveMatch.deployBase(forYou: true, name: PlayerBoardState.exBaseName, hp: PlayerBoardState.exBaseHP)
                            }
                            hapticCounter += 1
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title2)
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.teal)
                        .accessibilityLabel("Increase your Base HP by 1")
                    }
                }

                if board.hasActiveBase {
                    HStack(spacing: 6) {
                        Text("Quick damage:")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach([-1, -2, -3], id: \.self) { dmg in
                            Button("\(dmg)") {
                                liveMatch.adjustBaseHP(forYou: true, delta: dmg)
                                hapticCounter += 1
                            }
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .frame(minWidth: 36, minHeight: 34)
                            .foregroundStyle(.red)
                            .background(Color.red.opacity(0.12), in: Capsule())
                            .buttonStyle(.plain)
                        }
                        Button("Break") {
                            liveMatch.breakBase(forYou: true)
                            heavyHapticCounter += 1
                        }
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .foregroundStyle(.secondary)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            // Resources: 2 + 1 spacious layout (40×40pt targets) + native End Turn Button
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    compactCounterBox(
                        title: "Total Resources",
                        value: "\(board.resources)",
                        tint: .green,
                        minusLabel: "Decrease total resources",
                        plusLabel: "Increase total resources",
                        onMinus: { liveMatch.adjustResources(forYou: true, delta: -1); hapticCounter += 1 },
                        onPlus: { liveMatch.adjustResources(forYou: true, delta: 1); hapticCounter += 1 }
                    )
                    compactCounterBox(
                        title: "Active",
                        value: "\(board.activeResources)/\(board.resources)",
                        tint: .blue,
                        minusLabel: "Rest 1 resource",
                        plusLabel: "Set 1 resource active",
                        onMinus: { liveMatch.adjustActiveResources(forYou: true, delta: -1); hapticCounter += 1 },
                        onPlus: { liveMatch.adjustActiveResources(forYou: true, delta: 1); hapticCounter += 1 }
                    )
                }

                compactCounterBox(
                    title: "EX Resources (0–5)",
                    value: "\(board.exResources)",
                    tint: .orange,
                    minusLabel: "Spend 1 EX Resource",
                    plusLabel: "Add 1 EX Resource",
                    onMinus: { liveMatch.adjustEXResources(forYou: true, delta: -1); hapticCounter += 1 },
                    onPlus: { liveMatch.adjustEXResources(forYou: true, delta: 1); hapticCounter += 1 }
                )

                Button {
                    liveMatch.endTurn()
                    heavyHapticCounter += 1
                } label: {
                    Label(
                        liveMatch.isYourTurn
                            ? String(localized: "End Your Turn → Opp (+1 Res & Active)")
                            : String(localized: "End Opp Turn → You (+1 Res & Active)"),
                        systemImage: "forward.fill"
                    )
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(liveMatch.isYourTurn ? .blue : .red)
                .controlSize(.large)
            }

            HStack {
                Toggle("Took Mulligan", isOn: Bindable(liveMatch).didMulligan)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                if liveMatch.totalSeenCount > 0 {
                    Button("Reset Seen Cards") {
                        liveMatch.resetSeenForMulligan()
                        hapticCounter += 1
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var tableSafeCollapsedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "eye.slash.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Table-Safe Mode Active")
                    .font(.caption.weight(.bold))
                Text("Live Deck Tracker is hidden for in-store tournament play.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Show") {
                isTableSafeMode = false
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Live Deck Tracker

    private var liveDeckTrackerPane: some View {
        ScrollView {
            liveDeckTrackerSection
                .padding()
        }
    }

    private var liveDeckTrackerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Label("Live Deck Tracker", systemImage: "rectangle.stack.fill")
                    .font(.headline)
                InfoPopoverButton(
                    title: "Deck vs. Shields",
                    message: "At the start of a game, 6 face-down cards are placed as Shields and 44 remain in your draw deck (50 unseen total). Next-draw percentages divide remaining copies by your unseen cards."
                )
                Spacer()
                HStack(spacing: 6) {
                    Text("\(liveMatch.libraryCardCount) in deck")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .accessibleNumericTransition()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            (liveMatch.libraryCardCount <= 5 ? Color.red : Color.blue).opacity(0.14),
                            in: Capsule()
                        )
                        .foregroundStyle(liveMatch.libraryCardCount <= 5 ? Color.red : Color.blue)
                    Text("Seen \(liveMatch.totalSeenCount)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                        .foregroundStyle(.secondary)
                    Text("· \(liveMatch.yourBoard.shields) shields")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if liveMatch.isTrackerDesynced {
                Label("More cards marked seen than left in deck — tap Undo or restore a copy.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            // Pinned Outs Strip
            if !liveMatch.pinnedCards.isEmpty {
                pinnedOutsStrip
            }

            // Live Link Outs Strip (when a Link Unit has been seen and matching Pilots remain)
            if !liveMatch.liveLinkOutHints.isEmpty {
                liveLinkOutsStrip
            }

            // Live Category Odds Strip
            if !liveMatch.categoryOdds.isEmpty {
                categoryOddsStrip
            }

            // Search + Filter Bar (Stacked cleanly for compact iPhone / Dynamic Type)
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Find card to mark seen...", text: $searchText)
                        .font(.subheadline)
                        .textFieldStyle(.plain)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search text")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Picker("Filter", selection: $trackerFilter) {
                    ForEach(TrackerFilter.allCases) { f in
                        Text(f.localizedName).tag(f)
                    }
                }
                .pickerStyle(.segmented)
            }

            Text("Optional: tap cards as you draw them to see live draw odds. Tap ⭐ to watch a card.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            // 1-Tap Grouped Card List
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(groupedTrackedCards, id: \.type) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(group.type.displayName)s (\(group.items.reduce(0) { $0 + $1.remainingCopies }))")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        ForEach(group.items) { item in
                            trackedCardRow(item: item)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var pinnedOutsStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Watched Cards")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                Spacer()
                if liveMatch.pinnedCards.count > 1 && liveMatch.libraryCardCount > 0 {
                    Text("Any watched: \(liveMatch.anyPinnedNextDrawProbability.precisePercentFormatted)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.orange)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(liveMatch.pinnedCards) { item in
                        pinnedOutChip(item: item)
                    }
                }
            }
        }
    }

    private func pinnedOutChip(item: TrackedCardState) -> some View {
        let odds = liveMatch.nextDrawProbability(for: item)
        let oddsText = String(localized: "\(item.remainingCopies)/\(item.totalCopies) left · \(odds.precisePercentFormatted)")
        return Button {
            markCardSeenWithToast(item)
        } label: {
            HStack(spacing: 8) {
                CardArtworkView(imageName: item.variant.imageName, size: .thumbnail, cornerRadius: 5)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.card.name)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(oddsText)
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(item.isDepleted ? Color.secondary : Color.orange)
                }
            }
            .padding(8)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(item.isDepleted)
    }

    private var liveLinkOutsStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Link Pilots Left", systemImage: "link")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.blue)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(liveMatch.liveLinkOutHints.prefix(6)) { hint in
                        Button {
                            liveMatch.togglePin(cardCode: hint.pilot.card.code)
                            hapticCounter += 1
                        } label: {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(hint.pilot.card.name)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(hint.pilot.remainingCopies) left · \(hint.nextDrawProbability.precisePercentFormatted)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .foregroundStyle(.blue)
                                }
                                Image(systemName: hint.pilot.isPinned ? "star.fill" : "star")
                                    .font(.caption2)
                                    .foregroundStyle(hint.pilot.isPinned ? Color.orange : Color.secondary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var categoryOddsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(liveMatch.categoryOdds) { cat in
                    VStack(spacing: 2) {
                        Text(cat.label)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(cat.nextDrawProbability.percentFormatted)
                            .font(.caption.weight(.bold).monospacedDigit())
                        Text("\(cat.remainingCopies) left")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    private func trackedCardRow(item: TrackedCardState) -> some View {
        let odds = liveMatch.nextDrawProbability(for: item)
        return HStack(spacing: 8) {
            Button {
                detailCard = item.card
            } label: {
                CardArtworkView(imageName: item.variant.imageName, size: .thumbnail, cornerRadius: 5)
                    .frame(width: 34)
                    .opacity(item.isDepleted ? 0.35 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Inspect \(item.card.name)")

            Button {
                markCardSeenWithToast(item)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.card.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(item.isDepleted ? Color.secondary : Color.primary)
                        .strikethrough(item.isDepleted)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("Lv.\(item.card.level) · C\(item.card.cost)")
                            .foregroundStyle(.secondary)
                        if let stat = item.card.compactStatLabel {
                            Text(stat)
                                .foregroundStyle(.secondary)
                        }
                        if item.card.hasBurst {
                            Text("Burst")
                                .fontWeight(.bold)
                                .foregroundStyle(.pink)
                        }
                        Spacer()
                        Text(item.isDepleted || liveMatch.libraryCardCount == 0 ? "0%" : odds.precisePercentFormatted)
                            .fontWeight(.bold)
                            .foregroundStyle(item.isDepleted ? Color.secondary : Color.accentColor)
                    }
                    .font(.caption2.monospacedDigit())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(item.isDepleted)
            .accessibilityLabel("Mark 1 copy of \(item.card.name) seen")
            .accessibilityValue("\(item.remainingCopies) of \(item.totalCopies) left")

            HStack(spacing: 4) {
                Text("\(item.remainingCopies)/\(item.totalCopies)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
                    .frame(minWidth: 26)
                    .foregroundStyle(item.isDepleted ? Color.secondary : Color.primary)

                Button {
                    liveMatch.restoreCopy(cardCode: item.card.code)
                    hapticCounter += 1
                } label: {
                    Image(systemName: "arrow.uturn.left.circle")
                        .font(.body)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(item.seenCopies > 0 ? Color.secondary : Color.secondary.opacity(0.25))
                .disabled(item.seenCopies == 0)
                .accessibilityLabel("Restore 1 copy of \(item.card.name)")

                Button {
                    liveMatch.togglePin(cardCode: item.card.code)
                    hapticCounter += 1
                } label: {
                    Image(systemName: item.isPinned ? "star.fill" : "star")
                        .font(.body)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(item.isPinned ? Color.orange : Color.secondary.opacity(0.45))
                .accessibilityLabel(item.isPinned ? "Stop watching \(item.card.name)" : "Watch \(item.card.name)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func markCardSeenWithToast(_ item: TrackedCardState) {
        liveMatch.markSeen(cardCode: item.card.code)
        if !searchText.isEmpty {
            searchText = ""
        }
        hapticCounter += 1
        toastTask?.cancel()
        lastMarkedCardCode = item.card.code
        withReducedMotionAwareAnimation(reduceMotion, .snappy(duration: 0.2)) {
            lastMarkedToast = String(localized: "Seen: \(item.card.name)")
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withReducedMotionAwareAnimation(reduceMotion) {
                lastMarkedToast = nil
                lastMarkedCardCode = nil
            }
        }
    }
}
