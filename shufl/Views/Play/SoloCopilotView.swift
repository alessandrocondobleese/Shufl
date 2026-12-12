import SwiftUI

struct SoloCopilotView: View {
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let onEndMatch: () -> Void

    enum TrackerFilter: String, CaseIterable, Identifiable {
        case inDeck = "In Deck"
        case all = "All"
        case pinned = "Pinned"
        var id: String { rawValue }
    }

    @State private var trackerFilter: TrackerFilter = .inDeck
    @State private var searchText: String = ""
    @State private var detailCard: Card?

    private var filteredTrackedCards: [TrackedCardState] {
        liveMatch.trackedCards.filter { item in
            switch trackerFilter {
            case .inDeck:
                if item.remainingCopies == 0 { return false }
            case .pinned:
                if !item.isPinned { return false }
            case .all:
                break
            }
            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return item.card.name.localizedCaseInsensitiveContains(trimmed)
                    || item.card.code.localizedCaseInsensitiveContains(trimmed)
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topMatchBar
            Divider()

            if horizontalSizeClass == .regular {
                // iPhone Duo unfolded / iPad side-by-side live workspace
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 14) {
                            opponentStrip
                            yourBoardCard
                        }
                        .padding()
                    }
                    .frame(minWidth: 320, maxWidth: 420)

                    Divider()

                    liveDeckTrackerPane
                }
            } else {
                ScrollView {
                    VStack(spacing: 14) {
                        opponentStrip
                        yourBoardCard
                        liveDeckTrackerSection
                    }
                    .padding()
                }
            }
        }
        .navigationBarHidden(true)
        .sheet(item: $detailCard) { card in
            CardDetailSheet(card: card)
        }
    }

    // MARK: - Top Bar

    private var topMatchBar: some View {
        HStack(spacing: 10) {
            Text("Turn \(liveMatch.turnNumber)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.15), in: Capsule())
                .foregroundStyle(Color.accentColor)

            Button {
                liveMatch.toggleTimer()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: liveMatch.isTimerRunning ? "pause.fill" : "play.fill")
                        .font(.caption2)
                    Text(liveMatch.formattedTimer)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(timerTint)
                .background(timerTint.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                liveMatch.undoLastAction()
            } label: {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .foregroundStyle(liveMatch.canUndo ? Color.primary : Color.secondary.opacity(0.3))
            .disabled(!liveMatch.canUndo)

            Button("End") {
                onEndMatch()
            }
            .font(.subheadline.weight(.bold))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .foregroundStyle(.white)
            .background(Color.red, in: Capsule())
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var timerTint: Color {
        if liveMatch.isOvertime { return .red }
        if liveMatch.isLowTime { return .orange }
        return liveMatch.isTimerRunning ? .primary : .secondary
    }

    // MARK: - Opponent Compact Strip

    private var opponentStrip: some View {
        let opp = liveMatch.opponentBoard
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Text("Opponent")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    if !liveMatch.opponentColors.isEmpty {
                        ColorPipStack(colors: liveMatch.opponentColors, pipSize: 9)
                    }
                    if !liveMatch.opponentArchetype.isEmpty {
                        Text(liveMatch.opponentArchetype)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text("Lv.\(opp.effectiveLevel)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.secondary.opacity(0.14), in: Capsule())
            }

            HStack(spacing: 8) {
                compactCounterBox(
                    title: "Shields",
                    value: "\(opp.shields)",
                    tint: .blue,
                    onMinus: { liveMatch.adjustShields(forYou: false, delta: -1) },
                    onPlus: { liveMatch.adjustShields(forYou: false, delta: 1) }
                )

                compactCounterBox(
                    title: opp.baseName ?? "No Base",
                    value: opp.hasActiveBase ? "\(opp.baseHP) HP" : "—",
                    tint: .teal,
                    onMinus: { liveMatch.adjustBaseHP(forYou: false, delta: -1) },
                    onPlus: {
                        if opp.hasActiveBase {
                            liveMatch.adjustBaseHP(forYou: false, delta: 1)
                        } else {
                            liveMatch.deployBase(forYou: false, name: PlayerBoardState.exBaseName, hp: PlayerBoardState.exBaseHP)
                        }
                    }
                )

                compactCounterBox(
                    title: opp.hasEXResource ? "Res (+EX)" : "Res",
                    value: "\(opp.resources)",
                    tint: opp.hasEXResource ? .orange : .green,
                    onMinus: { liveMatch.adjustResources(forYou: false, delta: -1) },
                    onPlus: { liveMatch.adjustResources(forYou: false, delta: 1) }
                )
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func compactCounterBox(
        title: String,
        value: String,
        tint: Color,
        onMinus: @escaping () -> Void,
        onPlus: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(spacing: 6) {
                Button(action: onMinus) {
                    Image(systemName: "minus.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Text(value)
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Button(action: onPlus) {
                    Image(systemName: "plus.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(tint)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Your Board Card

    private var yourBoardCard: some View {
        let board = liveMatch.yourBoard

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(liveMatch.selectedDeckName.isEmpty ? "Your Board" : liveMatch.selectedDeckName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(liveMatch.goingFirst ? "Going 1st" : "Going 2nd")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Lv. \(board.effectiveLevel)")
                    .font(.headline.monospacedDigit())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: Capsule())
            }

            // Interactive 6-Shield Pips
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Shields (\(board.shields)/6)", systemImage: "shield.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if board.shields > 0 && liveMatch.unseenCardCount > 0 {
                        Text("Burst left: \(liveMatch.remainingShieldBurstChance.percentFormatted)")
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
                        } label: {
                            Image(systemName: isIntact ? "shield.fill" : "shield")
                                .font(.title3)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .foregroundStyle(isIntact ? Color.blue : Color.secondary.opacity(0.35))
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isIntact ? Color.blue.opacity(0.14) : Color.secondary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Base HP & Deploy Base Menu
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Base")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Menu {
                        Button("EX Base (3 HP)") {
                            liveMatch.deployBase(forYou: true, name: PlayerBoardState.exBaseName, hp: PlayerBoardState.exBaseHP)
                        }
                        if !liveMatch.deckBases.isEmpty {
                            Divider()
                            ForEach(liveMatch.deckBases) { base in
                                Button("\(base.name) (\(base.hp) HP)") {
                                    liveMatch.deployBase(forYou: true, name: base.name, hp: max(base.hp, 1))
                                }
                            }
                        }
                        Divider()
                        Button("No Base (Broken)", role: .destructive) {
                            liveMatch.breakBase(forYou: true)
                        }
                    } label: {
                        CompactMenuButtonLabel(
                            title: board.baseName ?? "No Base",
                            tint: board.hasActiveBase ? .teal : .secondary
                        )
                    }
                }

                Spacer()

                HStack(spacing: 12) {
                    Button {
                        liveMatch.adjustBaseHP(forYou: true, delta: -1)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.title2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(board.baseHP > 0 ? Color.red : Color.secondary.opacity(0.25))
                    .disabled(board.baseHP == 0)

                    Text(board.hasActiveBase ? "\(board.baseHP) HP" : "0 HP")
                        .font(.headline.monospacedDigit())
                        .frame(minWidth: 46)

                    Button {
                        if board.hasActiveBase {
                            liveMatch.adjustBaseHP(forYou: true, delta: 1)
                        } else {
                            liveMatch.deployBase(forYou: true, name: PlayerBoardState.exBaseName, hp: PlayerBoardState.exBaseHP)
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.teal)
                }
            }

            Divider()

            // Resources + EX Resource + Next Turn
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Resources")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button {
                            liveMatch.adjustResources(forYou: true, delta: -1)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(board.resources == 0)

                        Text("\(board.resources)")
                            .font(.title2.weight(.bold).monospacedDigit())
                            .frame(minWidth: 28)

                        Button {
                            liveMatch.adjustResources(forYou: true, delta: 1)
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.green)
                        }
                        .buttonStyle(.plain)
                        .disabled(board.resources >= PlayerBoardState.maxResources)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        liveMatch.toggleEXResource(forYou: true)
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: board.hasEXResource ? "sparkles" : "sparkles.slash")
                                .font(.subheadline.weight(.bold))
                            Text(board.hasEXResource ? "EX Ready" : "EX Used")
                                .font(.caption2.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(width: 82, height: 48)
                        .foregroundStyle(board.hasEXResource ? Color.white : Color.secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(board.hasEXResource ? Color.orange : Color.secondary.opacity(0.14))
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        liveMatch.nextTurn()
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "forward.fill")
                                .font(.subheadline.weight(.bold))
                            Text("Next Turn")
                                .font(.caption2.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(width: 82, height: 48)
                        .foregroundStyle(.white)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Toggle("Took Mulligan", isOn: Bindable(liveMatch).didMulligan)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
            HStack {
                Label("Live Deck Tracker", systemImage: "rectangle.stack.fill")
                    .font(.headline)
                Spacer()
                Text("\(liveMatch.unseenCardCount) unseen / \(liveMatch.totalMainCount)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            // Pinned Outs Strip
            if !liveMatch.pinnedCards.isEmpty {
                pinnedOutsStrip
            }

            // Live Category Odds Strip
            if !liveMatch.categoryOdds.isEmpty {
                categoryOddsStrip
            }

            // Search + Filter Bar
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Find card to mark seen...", text: $searchText)
                        .font(.caption)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Picker("Filter", selection: $trackerFilter) {
                    ForEach(TrackerFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 175)
            }

            Text("Tap any card to mark 1 copy drawn or seen. Tap ⭐ to pin an out.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            // 1-Tap Card List
            LazyVStack(spacing: 6) {
                ForEach(filteredTrackedCards) { item in
                    trackedCardRow(item: item)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var pinnedOutsStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Pinned Outs")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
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
        let oddsText = "\(item.remainingCopies)/\(item.totalCopies) left · \(odds.precisePercentFormatted)"
        return Button {
            liveMatch.markSeen(cardCode: item.card.code)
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
                            .font(.system(size: 9).monospacedDigit())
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
        return HStack(spacing: 10) {
            Button {
                detailCard = item.card
            } label: {
                CardArtworkView(imageName: item.variant.imageName, size: .thumbnail, cornerRadius: 5)
                    .frame(width: 34)
                    .opacity(item.isDepleted ? 0.35 : 1)
            }
            .buttonStyle(.plain)

            Button {
                liveMatch.markSeen(cardCode: item.card.code)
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
                        if item.card.hasBurst {
                            Text("Burst")
                                .fontWeight(.bold)
                                .foregroundStyle(.pink)
                        }
                        Spacer()
                        Text(item.isDepleted ? "0%" : odds.precisePercentFormatted)
                            .fontWeight(.bold)
                            .foregroundStyle(item.isDepleted ? Color.secondary : Color.accentColor)
                    }
                    .font(.caption2.monospacedDigit())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(item.isDepleted)

            HStack(spacing: 6) {
                Text("\(item.remainingCopies)/\(item.totalCopies)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .frame(minWidth: 28)
                    .foregroundStyle(item.isDepleted ? Color.secondary : Color.primary)

                Button {
                    liveMatch.restoreCopy(cardCode: item.card.code)
                } label: {
                    Image(systemName: "arrow.uturn.left.circle")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundStyle(item.seenCopies > 0 ? Color.secondary : Color.secondary.opacity(0.25))
                .disabled(item.seenCopies == 0)

                Button {
                    liveMatch.togglePin(cardCode: item.card.code)
                } label: {
                    Image(systemName: item.isPinned ? "star.fill" : "star")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundStyle(item.isPinned ? Color.orange : Color.secondary.opacity(0.45))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
