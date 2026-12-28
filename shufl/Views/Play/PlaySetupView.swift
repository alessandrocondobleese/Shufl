import SwiftData
import SwiftUI

struct PlaySetupView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(LiveMatchEngine.self) private var liveMatch

    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]
    @Query(sort: \MatchRecord.playedAt, order: .reverse) private var existingMatches: [MatchRecord]

    @State private var rollTriggerCount = 0

    private var activeDeck: Deck? {
        if let id = liveMatch.selectedDeckID,
           let matched = decks.first(where: { $0.id == id }) {
            return matched
        }
        return decks.first
    }

    private var archetypeSuggestions: [String] {
        MatchRecord.uniqueArchetypeSuggestions(from: existingMatches, limit: 6)
    }

    /// Historical Going 1st vs Going 2nd win rate hint for the selected deck to inform High Roll decisions.
    private var deckTurnOrderHint: (first: RecordSplit, second: RecordSplit)? {
        guard let deck = activeDeck else { return nil }
        let snaps = deck.safeMatches.map(\.analyticsSnapshot)
        guard snaps.count >= 2 else { return nil }
        let first = MatchAnalytics.split(snaps.filter { $0.turnOrder == .first })
        let second = MatchAnalytics.split(snaps.filter { $0.turnOrder == .second })
        guard first.total > 0 || second.total > 0 else { return nil }
        return (first, second)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                modePickerSection
                deckAndTurnSection
                timerAndOpponentSection
                startButton
            }
            .padding()
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Play")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.impact(weight: .medium), trigger: rollTriggerCount)
        .onAppear {
            syncSelectedDeck()
        }
        .onChange(of: liveMatch.pendingDeckID) {
            syncSelectedDeck()
        }
    }

    private func syncSelectedDeck() {
        if let pending = liveMatch.pendingDeckID {
            liveMatch.selectedDeckID = pending
            liveMatch.pendingDeckID = nil
        } else if liveMatch.selectedDeckID == nil || !decks.contains(where: { $0.id == liveMatch.selectedDeckID }) {
            liveMatch.selectedDeckID = decks.first?.id
        }
        // Beginner-friendly default: when user has 0 decks yet, default to 2-Player Table Counter so Play works immediately!
        if decks.isEmpty && liveMatch.mode == .soloCopilot {
            liveMatch.mode = .tabletop2P
        }
    }

    private var modePickerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose Mode")
                .font(.headline)

            HStack(spacing: 10) {
                ForEach(LiveMatchMode.allCases) { mode in
                    let isSelected = liveMatch.mode == mode
                    Button {
                        liveMatch.mode = mode
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: mode.systemImage)
                                    .font(.title3)
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                Spacer()
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.4))
                            }
                            Text(mode.displayName)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(mode.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.6)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(mode.displayName): \(mode.subtitle)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            Text("Solo Copilot is great for practice · Tabletop 2P is built for store tournaments.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var deckAndTurnSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Your Deck")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if decks.isEmpty {
                    Text("No decks yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Menu {
                        ForEach(decks) { deck in
                            Button {
                                liveMatch.selectedDeckID = deck.id
                            } label: {
                                if deck.id == activeDeck?.id {
                                    Label("\(deck.name) (v\(deck.currentVersionNumber))", systemImage: "checkmark")
                                } else {
                                    Text("\(deck.name) (v\(deck.currentVersionNumber))")
                                }
                            }
                        }
                    } label: {
                        CompactMenuButtonLabel(title: activeDeck.map { "\($0.name) (v\($0.currentVersionNumber))" } ?? String(localized: "Select Deck"))
                    }
                }
            }

            if liveMatch.mode == .soloCopilot && decks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Build a deck in the Decks tab to track draws in Solo Copilot, or use Tabletop 2P right away.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("Switch to Tabletop 2P") {
                        liveMatch.mode = .tabletop2P
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Turn Order")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        withAnimation(.snappy(duration: 0.25)) {
                            liveMatch.rollForTurnOrder()
                            rollTriggerCount += 1
                        }
                    } label: {
                        Label("Roll 2 Dice", systemImage: "die.face.5.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(Color.accentColor)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Roll two dice each for High Roll turn order")
                }

                if let roll = liveMatch.lastHighRoll {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            HStack(spacing: 4) {
                                Text("You:")
                                    .foregroundStyle(.secondary)
                                Image(systemName: "die.face.\(roll.yourDie1).fill")
                                Image(systemName: "die.face.\(roll.yourDie2).fill")
                                Text("\(roll.yourTotal)")
                                    .fontWeight(.bold)
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                            }
                            .foregroundStyle(roll.winner == .you ? Color.blue : Color.primary)

                            Spacer()

                            HStack(spacing: 4) {
                                Text("Opp:")
                                    .foregroundStyle(.secondary)
                                Image(systemName: "die.face.\(roll.opponentDie1).fill")
                                Image(systemName: "die.face.\(roll.opponentDie2).fill")
                                Text("\(roll.opponentTotal)")
                                    .fontWeight(.bold)
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                            }
                            .foregroundStyle(roll.winner == .opponent ? Color.red : Color.primary)
                        }
                        .font(.caption)

                        Text(roll.summaryText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(
                                roll.winner == .you ? Color.blue : (roll.winner == .opponent ? Color.red : Color.orange)
                            )
                    }
                    .id(rollTriggerCount)
                    .padding(10)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let hint = deckTurnOrderHint {
                    let firstStr = hint.first.total > 0 ? "\(hint.first.winRate.percentFormatted) (\(hint.first.recordString))" : "—"
                    let secondStr = hint.second.total > 0 ? "\(hint.second.winRate.percentFormatted) (\(hint.second.recordString))" : "—"
                    HStack(spacing: 6) {
                        Image(systemName: "chart.bar.xaxis")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                        Text("Win Rate · Going 1st: \(firstStr) vs 2nd: \(secondStr)")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Picker("Turn Order", selection: Bindable(liveMatch).goingFirst) {
                    Text("Going 1st").tag(true)
                    Text("Going 2nd (EX)").tag(false)
                }
                .pickerStyle(.segmented)

                Text(
                    liveMatch.goingFirst
                        ? "Going 1st: starts with 1 active Resource & draws on Turn 1. Both start with 6 Shields + EX Base (3 HP)."
                        : "Going 2nd: starts with 1 single-use EX Resource (+1 Lv/Cost). Both start with 6 Shields + EX Base (3 HP)."
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var timerAndOpponentSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Round Timer")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)

                Picker("Round Timer", selection: Bindable(liveMatch).timerPreset) {
                    ForEach(RoundTimerPreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Opponent (Optional)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !liveMatch.opponentColors.isEmpty || !liveMatch.opponentArchetype.isEmpty {
                        Button("Clear") {
                            liveMatch.opponentColors = []
                            liveMatch.opponentArchetype = ""
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.red)
                    }
                }

                HStack(spacing: 8) {
                    ForEach(GundamColor.allCases) { color in
                        let isSelected = liveMatch.opponentColors.contains(color)
                        Button {
                            toggleOpponentColor(color)
                        } label: {
                            VStack(spacing: 3) {
                                Circle()
                                    .fill(color.swiftUIColor)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(isSelected ? Color.primary : Color.primary.opacity(0.2), lineWidth: isSelected ? 2.2 : 0.75)
                                    )
                                    .frame(width: 24, height: 24)
                                Text(color.shortCode)
                                    .font(.caption2.weight(isSelected ? .bold : .regular))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? color.swiftUIColor.opacity(0.18) : .clear)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(color.localizedName) opponent color")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }

                TextField("Opponent's deck (e.g. Blue/White Wing, Zeon Rush)", text: Bindable(liveMatch).opponentArchetype)
                    .textFieldStyle(.roundedBorder)

                if !archetypeSuggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(archetypeSuggestions, id: \.self) { suggestion in
                                Button(suggestion) {
                                    liveMatch.opponentArchetype = suggestion
                                    if let matched = existingMatches.first(where: {
                                        $0.opponentArchetype.caseInsensitiveCompare(suggestion) == .orderedSame
                                            && !$0.opponentColors.isEmpty
                                    }) {
                                        liveMatch.opponentColors = matched.opponentColors
                                    }
                                }
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(.secondary.opacity(0.12), in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var startButton: some View {
        VStack(alignment: .leading, spacing: 8) {
            if liveMatch.mode == .soloCopilot, let deck = activeDeck, deck.totalCount(in: .main) == 0 {
                Label("This deck has no cards yet — add cards for live draw odds, or switch to Tabletop 2P.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button {
                startLiveMatch()
            } label: {
                if liveMatch.mode == .soloCopilot && !catalog.isLoaded {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading Card Catalog...")
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                } else {
                    Label("Start \(liveMatch.mode.displayName)", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(liveMatch.mode == .soloCopilot && (activeDeck == nil || !catalog.isLoaded))
        }
    }

    private func toggleOpponentColor(_ color: GundamColor) {
        if let idx = liveMatch.opponentColors.firstIndex(of: color) {
            liveMatch.opponentColors.remove(at: idx)
        } else {
            if liveMatch.opponentColors.count >= 2 {
                liveMatch.opponentColors.removeFirst()
            }
            liveMatch.opponentColors.append(color)
        }
    }

    private func startLiveMatch() {
        let deck = activeDeck
        let entries = deck?.resolvedEntries(using: catalog) ?? []
        liveMatch.startMatch(
            deckName: deck?.name ?? String(localized: "Quick Match"),
            deckID: deck?.id,
            deckVersion: deck?.currentVersionNumber ?? 1,
            entries: entries
        )
    }
}
