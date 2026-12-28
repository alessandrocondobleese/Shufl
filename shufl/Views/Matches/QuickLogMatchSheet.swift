import SwiftData
import SwiftUI

struct QuickLogMatchSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]
    @Query(sort: \MatchSession.date, order: .reverse) private var sessions: [MatchSession]
    @Query(sort: \MatchRecord.playedAt, order: .reverse) private var existingMatches: [MatchRecord]

    var preselectedDeck: Deck? = nil
    var preselectedSession: MatchSession? = nil
    var editingRecord: MatchRecord? = nil

    @State private var selectedDeckID: UUID?
    @State private var quickDeckLabel: String = String(localized: "Quick Match")
    @State private var deckVersionNumber: Int = 1
    @State private var outcome: MatchOutcome = .win
    @State private var turnOrder: TurnOrder = .first
    @State private var opponentColors: Set<GundamColor> = []
    @State private var opponentArchetype: String = ""
    @State private var didMulligan: Bool = false
    @State private var context: MatchContext = .locals
    @State private var selectedSessionID: UUID?
    @State private var keyCardCode: String? = nil
    @State private var decidingFactor: MatchDecidingFactor? = nil
    @State private var isRulesDispute: Bool = false
    @State private var rulesDisputeReason: String = ""
    @State private var notes: String = ""

    @State private var showingNewSession = false
    @State private var newSessionName = ""
    @State private var newSessionLocation = ""
    @State private var hasHydrated = false
    @State private var showMoreDetails = false
    @State private var saveHapticCount = 0

    private var selectedDeck: Deck? {
        if let id = selectedDeckID {
            return decks.first(where: { $0.id == id })
        }
        // When editing a match whose original deck was deleted, do NOT hijack another deck automatically!
        if editingRecord != nil {
            return nil
        }
        return preselectedDeck ?? decks.first
    }

    private var selectedSession: MatchSession? {
        guard let id = selectedSessionID else { return nil }
        return sessions.first(where: { $0.id == id })
    }

    private var archetypeSuggestions: [String] {
        let unique = MatchRecord.uniqueArchetypeSuggestions(from: existingMatches, limit: 24)
        let query = opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            return Array(unique.prefix(8))
        }
        return unique.filter {
            $0.localizedCaseInsensitiveContains(query) && $0.caseInsensitiveCompare(query) != .orderedSame
        }.prefix(6).map { $0 }
    }

    private var deckCardsForMVP: [Card] {
        guard let deck = selectedDeck else { return [] }
        let codes = Array(Set(deck.entries(in: .main).map(\.cardCode)))
        return codes.compactMap { catalog.card(for: $0) }
            .sorted { ($0.level, $0.name) < ($1.level, $1.name) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Deck & Result") {
                    if decks.isEmpty && editingRecord == nil {
                        TextField("Deck Name (saved with match)", text: $quickDeckLabel)
                    } else if !decks.isEmpty {
                        Picker("Deck", selection: $selectedDeckID) {
                            if let existing = editingRecord, existing.deck == nil {
                                Text("\(existing.resolvedDeckName) (Deleted)")
                                    .tag(UUID?.none)
                            }
                            ForEach(decks) { deck in
                                Text("\(deck.name) (v\(deck.currentVersionNumber))")
                                    .tag(Optional(deck.id))
                            }
                        }
                        .onChange(of: selectedDeckID) {
                            guard hasHydrated else { return }
                            if let deck = selectedDeck {
                                deckVersionNumber = deck.currentVersionNumber
                                keyCardCode = nil
                            }
                        }
                    } else if let existing = editingRecord {
                        LabeledContent("Deck", value: "\(existing.resolvedDeckName) (v\(existing.deckVersionNumber))")
                    }

                    // Outcome 3-button fast selector
                    HStack(spacing: 8) {
                        ForEach(MatchOutcome.allCases) { item in
                            let isSelected = outcome == item
                            Button {
                                outcome = item
                            } label: {
                                Text(item.displayName)
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(isSelected ? .white : item.accentColor)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isSelected ? item.accentColor : item.accentColor.opacity(0.14))
                                    )
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Result: \(item.displayName)")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 2)

                    Picker("Turn Order", selection: $turnOrder) {
                        ForEach(TurnOrder.allCases) { order in
                            Text(order.displayName).tag(order)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Opponent Matchup") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Opponent Colors (up to 2)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            ForEach(GundamColor.allCases) { color in
                                let isSelected = opponentColors.contains(color)
                                Button {
                                    toggleOpponentColor(color)
                                } label: {
                                    VStack(spacing: 3) {
                                        Circle()
                                            .fill(color.swiftUIColor)
                                            .overlay(
                                                Circle()
                                                    .strokeBorder(isSelected ? Color.primary : color.contrastStrokeColor, lineWidth: isSelected ? 2.5 : 0.85)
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
                                .buttonStyle(.borderless)
                                .accessibilityLabel("\(color.localizedName) opponent color")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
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
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(.secondary.opacity(0.12), in: Capsule())
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }

                Section("Details (Optional)") {
                    Toggle("Took Mulligan", isOn: $didMulligan)

                    Picker("Play Setting", selection: $context) {
                        ForEach(MatchContext.allCases) { ctx in
                            Label(ctx.displayName, systemImage: ctx.systemImage).tag(ctx)
                        }
                    }

                    TextField("Notes (misplays, key turns, tech cards...)", text: $notes, axis: .vertical)
                        .lineLimit(2...5)

                    DisclosureGroup("More Details (Optional)", isExpanded: $showMoreDetails) {
                        HStack {
                            Picker("Session / Event", selection: $selectedSessionID) {
                                Text("None").tag(UUID?.none)
                                ForEach(sessions) { session in
                                    Text(session.displayName).tag(Optional(session.id))
                                }
                            }
                            Button {
                                newSessionName = ""
                                newSessionLocation = ""
                                showingNewSession = true
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityLabel("Create new session")
                        }

                        if !deckCardsForMVP.isEmpty {
                            Picker("Key / MVP Card", selection: $keyCardCode) {
                                Text("None").tag(String?.none)
                                ForEach(deckCardsForMVP) { card in
                                    Text("\(card.name) (\(card.code))").tag(Optional(card.code))
                                }
                            }
                        }

                        if let deck = selectedDeck, !deck.safeSnapshots.isEmpty {
                            Stepper("Deck Version: v\(deckVersionNumber)", value: $deckVersionNumber, in: 1...max(deck.currentVersionNumber, 1))
                        }

                        Picker("Deciding Factor", selection: $decidingFactor) {
                            Text("None").tag(MatchDecidingFactor?.none)
                            ForEach(MatchDecidingFactor.allCases) { factor in
                                Label(factor.displayName, systemImage: factor.systemImage).tag(Optional(factor))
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
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .foregroundStyle(isSelected ? .white : .orange)
                                        .background(
                                            Capsule().fill(isSelected ? Color.orange : Color.orange.opacity(0.14))
                                        )
                                        .buttonStyle(.borderless)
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
            }
            .scrollDismissesKeyboard(.interactively)
            .sensoryFeedback(.selection, trigger: outcome)
            .sensoryFeedback(.success, trigger: saveHapticCount)
            .navigationTitle(editingRecord == nil ? "Log Match" : "Edit Match")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        saveMatch()
                    }
                    .fontWeight(.semibold)
                }
            }
            .alert("New Session", isPresented: $showingNewSession) {
                TextField("Name (e.g. Friday Locals)", text: $newSessionName)
                TextField("Location / Store (optional)", text: $newSessionLocation)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let trimmedName = newSessionName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedLoc = newSessionLocation.trimmingCharacters(in: .whitespacesAndNewlines)
                    let session = MatchSession(
                        name: trimmedName.isEmpty ? String(localized: "Locals Session") : trimmedName,
                        context: context,
                        location: trimmedLoc
                    )
                    modelContext.insert(session)
                    selectedSessionID = session.id
                }
            }
            .onAppear {
                hasHydrated = false
                if let record = editingRecord {
                    selectedDeckID = record.deck?.id
                    deckVersionNumber = record.deckVersionNumber
                    outcome = record.outcome
                    turnOrder = record.turnOrder
                    opponentColors = Set(record.opponentColors)
                    opponentArchetype = record.opponentArchetype
                    didMulligan = record.didMulligan
                    context = record.context
                    selectedSessionID = record.session?.id
                    keyCardCode = record.keyCardCode
                    decidingFactor = record.decidingFactor
                    isRulesDispute = record.isRulesDispute
                    rulesDisputeReason = record.rulesDisputeReason
                    notes = record.notes
                    showMoreDetails = (record.session != nil || record.keyCardCode != nil || record.decidingFactor != nil || record.isRulesDispute)
                } else {
                    if selectedDeckID == nil {
                        let initial = preselectedDeck ?? decks.first
                        selectedDeckID = initial?.id
                        deckVersionNumber = initial?.currentVersionNumber ?? 1
                    }
                    if selectedSessionID == nil {
                        if let preselectedSession {
                            selectedSessionID = preselectedSession.id
                            context = preselectedSession.context
                            showMoreDetails = true
                        } else if let latest = sessions.first,
                                  Date().timeIntervalSince(latest.date) <= 24 * 60 * 60 {
                            selectedSessionID = latest.id
                            context = latest.context
                        }
                    }
                }
                Task { @MainActor in
                    hasHydrated = true
                }
            }
        }
    }

    private func toggleOpponentColor(_ color: GundamColor) {
        if opponentColors.contains(color) {
            opponentColors.remove(color)
        } else if opponentColors.count < 2 {
            opponentColors.insert(color)
        } else {
            if let first = GundamColor.allCases.first(where: { opponentColors.contains($0) }) {
                opponentColors.remove(first)
            }
            opponentColors.insert(color)
        }
    }

    private func saveMatch() {
        let orderedColors = GundamColor.allCases.filter { opponentColors.contains($0) }
        if let existing = editingRecord {
            if let deck = selectedDeck {
                existing.deck = deck
                existing.deckNameSnapshot = deck.name
                deck.updatedAt = Date()
            }
            existing.deckVersionNumber = deckVersionNumber
            existing.outcome = outcome
            existing.turnOrder = turnOrder
            existing.opponentColors = orderedColors
            existing.opponentArchetype = opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines)
            existing.didMulligan = didMulligan
            existing.context = context
            existing.session = selectedSession
            existing.keyCardCode = keyCardCode
            existing.decidingFactor = decidingFactor
            existing.isRulesDispute = isRulesDispute
            existing.rulesDisputeReason = isRulesDispute ? rulesDisputeReason.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            existing.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            try? modelContext.save()
            saveHapticCount += 1
            dismiss()
            return
        }

        let deck = selectedDeck
        let trimmedQuick = quickDeckLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let deckNameSnapshot = deck?.name ?? (trimmedQuick.isEmpty ? String(localized: "Quick Match") : trimmedQuick)
        let record = MatchRecord(
            deckNameSnapshot: deckNameSnapshot,
            deckVersionNumber: deck != nil ? deckVersionNumber : 1,
            outcome: outcome,
            turnOrder: turnOrder,
            opponentColors: orderedColors,
            opponentArchetype: opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines),
            didMulligan: didMulligan,
            context: context,
            keyCardCode: keyCardCode,
            decidingFactor: decidingFactor,
            isRulesDispute: isRulesDispute,
            rulesDisputeReason: isRulesDispute ? rulesDisputeReason.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            playedAt: Date()
        )
        modelContext.insert(record)
        record.deck = deck
        record.session = selectedSession
        deck?.updatedAt = Date()
        try? modelContext.save()
        saveHapticCount += 1
        dismiss()
    }
}
