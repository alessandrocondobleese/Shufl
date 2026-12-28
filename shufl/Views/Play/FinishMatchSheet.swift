import SwiftData
import SwiftUI

struct FinishMatchSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]
    @Query(sort: \MatchSession.date, order: .reverse) private var sessions: [MatchSession]
    @Query(sort: \MatchRecord.playedAt, order: .reverse) private var existingMatches: [MatchRecord]

    @State private var selectedDeckID: UUID? = nil
    @State private var quickDeckLabel: String = String(localized: "Quick Match")
    @State private var outcome: MatchOutcome = .win
    @State private var turnOrder: TurnOrder = .first
    @State private var didMulligan: Bool = false
    @State private var opponentColors: Set<GundamColor> = []
    @State private var opponentArchetype: String = ""
    @State private var context: MatchContext = .locals
    @State private var selectedSessionID: UUID? = nil
    @State private var keyCardCode: String? = nil
    @State private var decidingFactor: MatchDecidingFactor? = nil
    @State private var isRulesDispute: Bool = false
    @State private var rulesDisputeReason: String = ""
    @State private var notes: String = ""
    @State private var showingDiscardConfirm = false
    @State private var showingNewSessionAlert = false
    @State private var newSessionTitle = ""
    @State private var showMoreDetails = false
    @State private var saveHapticCount = 0

    private var linkedDeck: Deck? {
        if let id = selectedDeckID, let match = decks.first(where: { $0.id == id }) {
            return match
        }
        if let id = liveMatch.selectedDeckID, let match = decks.first(where: { $0.id == id }) {
            return match
        }
        return decks.first
    }

    private var selectedSession: MatchSession? {
        guard let id = selectedSessionID else { return nil }
        return sessions.first(where: { $0.id == id })
    }

    private var archetypeSuggestions: [String] {
        MatchRecord.uniqueArchetypeSuggestions(from: existingMatches, limit: 6)
    }

    private var deckCardsForMVP: [Card] {
        guard let deck = linkedDeck else { return [] }
        let codes = Array(Set(deck.entries(in: .main).map(\.cardCode)))
        return codes.compactMap { catalog.card(for: $0) }
            .sorted { ($0.level, $0.name) < ($1.level, $1.name) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Match Result") {
                    HStack(spacing: 8) {
                        ForEach(MatchOutcome.allCases) { item in
                            let isSelected = outcome == item
                            Button {
                                outcome = item
                            } label: {
                                Text(item.displayName)
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .foregroundStyle(isSelected ? .white : item.accentColor)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isSelected ? item.accentColor : item.accentColor.opacity(0.14))
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 2)

                    if decks.isEmpty {
                        TextField("Deck Name (saved with match)", text: $quickDeckLabel)
                    } else {
                        Picker("Deck", selection: $selectedDeckID) {
                            ForEach(decks) { deck in
                                Text("\(deck.name) (v\(deck.currentVersionNumber))").tag(Optional(deck.id))
                            }
                        }
                    }

                    Picker("Turn Order", selection: $turnOrder) {
                        Text("Going 1st").tag(TurnOrder.first)
                        Text("Going 2nd (EX)").tag(TurnOrder.second)
                    }
                    .pickerStyle(.segmented)

                    Toggle("Took Mulligan", isOn: $didMulligan)
                }

                Section("Opponent") {
                    HStack(spacing: 8) {
                        ForEach(GundamColor.allCases) { color in
                            let isSelected = opponentColors.contains(color)
                            Button {
                                toggleColor(color)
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

                    TextField("Deck name (optional — colors alone work too)", text: $opponentArchetype)

                    if !archetypeSuggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(archetypeSuggestions, id: \.self) { suggestion in
                                    Button(suggestion) {
                                        opponentArchetype = suggestion
                                        if let matched = existingMatches.first(where: {
                                            $0.opponentArchetype.caseInsensitiveCompare(suggestion) == .orderedSame
                                                && !$0.opponentColors.isEmpty
                                        }) {
                                            opponentColors = Set(matched.opponentColors)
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

                Section("Details") {
                    Picker("Play Setting", selection: $context) {
                        ForEach(MatchContext.allCases) { ctx in
                            Label(ctx.displayName, systemImage: ctx.systemImage).tag(ctx)
                        }
                    }

                    TextField("Notes (misplays, key turns, tech cards...)", text: $notes, axis: .vertical)
                        .lineLimit(2...4)

                    DisclosureGroup("More Details (Optional)", isExpanded: $showMoreDetails) {
                        HStack {
                            Picker("Session / Event", selection: $selectedSessionID) {
                                Text("None").tag(UUID?.none)
                                ForEach(sessions) { session in
                                    Text(session.displayName).tag(Optional(session.id))
                                }
                            }
                            Button {
                                newSessionTitle = ""
                                showingNewSessionAlert = true
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Create new session")
                        }

                        Picker("Deciding Factor", selection: $decidingFactor) {
                            Text("None").tag(MatchDecidingFactor?.none)
                            ForEach(MatchDecidingFactor.allCases) { factor in
                                Label(factor.displayName, systemImage: factor.systemImage).tag(Optional(factor))
                            }
                        }

                        if !deckCardsForMVP.isEmpty {
                            Picker("Key / MVP Card", selection: $keyCardCode) {
                                Text("None").tag(String?.none)
                                ForEach(deckCardsForMVP) { card in
                                    Text("\(card.name) (\(card.code))").tag(Optional(card.code))
                                }
                            }
                        }

                        Toggle(isOn: $isRulesDispute) {
                            Label("Flag as Irregular Game", systemImage: "exclamationmark.shield")
                        }
                        .tint(.orange)

                        if isRulesDispute {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(MatchRecord.rulesDisputePresets, id: \.self) { preset in
                                        let isSelected = rulesDisputeReason == preset
                                        Button(preset) {
                                            rulesDisputeReason = isSelected ? "" : preset
                                        }
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .foregroundStyle(isSelected ? .white : .orange)
                                        .background(
                                            Capsule().fill(isSelected ? Color.orange : Color.orange.opacity(0.14))
                                        )
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            TextField("What happened? (optional)", text: $rulesDisputeReason)

                            Text("Flagged games stay in your match history and sessions, but are excluded from deck win rate stats by default.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Button {
                        saveAndEnd(playAgainSameOpponent: true)
                    } label: {
                        Label("Save & Rematch Same Opponent", systemImage: "arrow.clockwise.circle.fill")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }

                    Button(role: .destructive) {
                        showingDiscardConfirm = true
                    } label: {
                        Text("End Without Saving")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .sensoryFeedback(.selection, trigger: outcome)
            .sensoryFeedback(.success, trigger: saveHapticCount)
            .navigationTitle("Finish Match")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Resume") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        saveAndEnd()
                    }
                    .fontWeight(.semibold)
                }
            }
            .alert("New Session", isPresented: $showingNewSessionAlert) {
                TextField("e.g. Friday Locals, Regional", text: $newSessionTitle)
                Button("Create") {
                    let trimmed = newSessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let session = MatchSession(
                        name: trimmed.isEmpty ? String(localized: "Locals Session") : trimmed,
                        context: context
                    )
                    modelContext.insert(session)
                    selectedSessionID = session.id
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("End match without saving?", isPresented: $showingDiscardConfirm, titleVisibility: .visible) {
                Button("Discard Match", role: .destructive) {
                    liveMatch.endAndResetMatch()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear {
                if let id = liveMatch.selectedDeckID, decks.contains(where: { $0.id == id }) {
                    selectedDeckID = id
                } else {
                    selectedDeckID = decks.first?.id
                }
                turnOrder = liveMatch.goingFirst ? .first : .second
                didMulligan = liveMatch.didMulligan
                opponentColors = Set(liveMatch.opponentColors)
                opponentArchetype = liveMatch.opponentArchetype
                notes = liveMatch.generatedMatchNote

                // Sticky session: default to latest session from the past 24 hours & sync its Play Setting
                if let latest = sessions.first,
                   Date().timeIntervalSince(latest.date) <= 24 * 60 * 60 {
                    selectedSessionID = latest.id
                    context = latest.context
                }

                // Official Gundam TCG rule: 0 Shields only loses when Base is ALSO broken (not behind an active Base)
                let oppDefeated = liveMatch.opponentBoard.shields == 0 && !liveMatch.opponentBoard.hasActiveBase
                let youDefeated = liveMatch.yourBoard.shields == 0 && !liveMatch.yourBoard.hasActiveBase
                if oppDefeated && !youDefeated {
                    outcome = .win
                } else if youDefeated && !oppDefeated {
                    outcome = .loss
                }
            }
        }
    }

    private func toggleColor(_ color: GundamColor) {
        if opponentColors.contains(color) {
            opponentColors.remove(color)
        } else {
            if opponentColors.count >= 2, let first = GundamColor.allCases.first(where: { opponentColors.contains($0) }) {
                opponentColors.remove(first)
            }
            opponentColors.insert(color)
        }
    }

    private func saveAndEnd(playAgainSameOpponent: Bool = false) {
        let orderedColors = GundamColor.allCases.filter { opponentColors.contains($0) }
        let trimmedArchetype = opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines)
        if let deck = linkedDeck {
            let record = MatchRecord(
                deckNameSnapshot: deck.name,
                deckVersionNumber: deck.id == liveMatch.selectedDeckID ? liveMatch.selectedDeckVersion : deck.currentVersionNumber,
                outcome: outcome,
                turnOrder: turnOrder,
                opponentColors: orderedColors,
                opponentArchetype: trimmedArchetype,
                didMulligan: didMulligan,
                context: context,
                keyCardCode: keyCardCode,
                turnCount: liveMatch.turnNumber,
                decidingFactor: decidingFactor,
                isRulesDispute: isRulesDispute,
                rulesDisputeReason: isRulesDispute ? rulesDisputeReason.trimmingCharacters(in: .whitespacesAndNewlines) : "",
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                playedAt: Date()
            )
            modelContext.insert(record)
            record.deck = deck
            record.session = selectedSession
            deck.updatedAt = Date()
        } else {
            let fallbackName = quickDeckLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let record = MatchRecord(
                deckNameSnapshot: fallbackName.isEmpty ? String(localized: "Quick Match") : fallbackName,
                deckVersionNumber: 1,
                outcome: outcome,
                turnOrder: turnOrder,
                opponentColors: orderedColors,
                opponentArchetype: trimmedArchetype,
                didMulligan: didMulligan,
                context: context,
                turnCount: liveMatch.turnNumber,
                decidingFactor: decidingFactor,
                isRulesDispute: isRulesDispute,
                rulesDisputeReason: isRulesDispute ? rulesDisputeReason.trimmingCharacters(in: .whitespacesAndNewlines) : "",
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                playedAt: Date()
            )
            modelContext.insert(record)
            record.session = selectedSession
        }
        try? modelContext.save()
        saveHapticCount += 1
        if playAgainSameOpponent {
            liveMatch.opponentColors = orderedColors
            liveMatch.opponentArchetype = trimmedArchetype
            liveMatch.endAndResetMatch(keepOpponentInfo: true)
        } else {
            liveMatch.endAndResetMatch(keepOpponentInfo: false)
        }
        dismiss()
    }
}
