import SwiftData
import SwiftUI

struct PlaySetupView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(LiveMatchEngine.self) private var liveMatch

    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]
    @Query(sort: \MatchRecord.playedAt, order: .reverse) private var existingMatches: [MatchRecord]

    private var activeDeck: Deck? {
        if let id = liveMatch.selectedDeckID {
            return decks.first(where: { $0.id == id })
        }
        return decks.first
    }

    private var archetypeSuggestions: [String] {
        let unique = Array(
            NSOrderedSet(
                array: existingMatches
                    .map { $0.opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        ) as? [String] ?? []
        return Array(unique.prefix(6))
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
        }
        .navigationTitle("Play")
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
        } else if liveMatch.selectedDeckID == nil {
            liveMatch.selectedDeckID = decks.first?.id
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
                }
            }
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
                        CompactMenuButtonLabel(title: activeDeck.map { "\($0.name) (v\($0.currentVersionNumber))" } ?? "Select Deck")
                    }
                }
            }

            if liveMatch.mode == .soloCopilot && decks.isEmpty {
                Label("Create a deck in the Decks tab to enable the Live Deck Tracker, or switch to Tabletop 2P.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Turn Order")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        liveMatch.rollForTurnOrder()
                    } label: {
                        Label("High Roll (2d6)", systemImage: "die.face.5.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(Color.accentColor)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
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
                    .padding(10)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                Picker("Turn Order", selection: Bindable(liveMatch).goingFirst) {
                    Text("Going 1st").tag(true)
                    Text("Going 2nd (EX)").tag(false)
                }
                .pickerStyle(.segmented)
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
                Text("Opponent (Optional — can add later)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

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
                                    .frame(width: 22, height: 22)
                                Text(color.shortCode)
                                    .font(.caption2.weight(isSelected ? .bold : .regular))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? color.swiftUIColor.opacity(0.18) : .clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                TextField("Opponent deck / archetype...", text: Bindable(liveMatch).opponentArchetype)
                    .textFieldStyle(.roundedBorder)

                if !archetypeSuggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(archetypeSuggestions, id: \.self) { suggestion in
                                Button(suggestion) {
                                    liveMatch.opponentArchetype = suggestion
                                }
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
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
        Button {
            let entries = activeDeck?.resolvedEntries(using: catalog) ?? []
            liveMatch.startMatch(
                deckName: activeDeck?.name ?? "Quick Match",
                deckID: activeDeck?.id,
                deckVersion: activeDeck?.currentVersionNumber ?? 1,
                entries: entries
            )
        } label: {
            Label("Start \(liveMatch.mode.displayName)", systemImage: "play.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .disabled(liveMatch.mode == .soloCopilot && activeDeck == nil)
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
}
