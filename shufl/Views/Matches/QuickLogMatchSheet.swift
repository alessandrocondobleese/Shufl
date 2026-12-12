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

    @State private var selectedDeckID: UUID?
    @State private var deckVersionNumber: Int = 1
    @State private var outcome: MatchOutcome = .win
    @State private var turnOrder: TurnOrder = .first
    @State private var opponentColors: Set<GundamColor> = []
    @State private var opponentArchetype: String = ""
    @State private var didMulligan: Bool = false
    @State private var context: MatchContext = .locals
    @State private var selectedSessionID: UUID?
    @State private var keyCardCode: String? = nil
    @State private var notes: String = ""

    @State private var showingNewSession = false
    @State private var newSessionName = ""
    @State private var newSessionLocation = ""

    private var selectedDeck: Deck? {
        if let id = selectedDeckID {
            return decks.first(where: { $0.id == id })
        }
        return preselectedDeck ?? decks.first
    }

    private var selectedSession: MatchSession? {
        guard let id = selectedSessionID else { return nil }
        return sessions.first(where: { $0.id == id })
    }

    private var archetypeSuggestions: [String] {
        let unique = Array(
            NSOrderedSet(
                array: existingMatches
                    .map { $0.opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        ) as? [String] ?? []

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
                if decks.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "Create a Deck First",
                            systemImage: "square.stack.3d.up",
                            description: Text("Matches are tracked per deck. Create a deck in the Decks tab to start logging games.")
                        )
                    }
                } else {
                    Section("Deck & Result") {
                        Picker("Deck", selection: $selectedDeckID) {
                            ForEach(decks) { deck in
                                Text("\(deck.name) (v\(deck.currentVersionNumber))")
                                    .tag(Optional(deck.id))
                            }
                        }
                        .onChange(of: selectedDeckID) {
                            if let deck = selectedDeck {
                                deckVersionNumber = deck.currentVersionNumber
                                keyCardCode = nil
                            }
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
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .foregroundStyle(isSelected ? .white : item.accentColor)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(isSelected ? item.accentColor : item.accentColor.opacity(0.14))
                                        )
                                }
                                .buttonStyle(.plain)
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
                                                        .strokeBorder(isSelected ? Color.primary : Color.primary.opacity(0.2), lineWidth: isSelected ? 2.5 : 0.75)
                                                )
                                                .frame(width: 24, height: 24)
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
                        }

                        TextField("Archetype / Deck (e.g. Freedom Control)", text: $opponentArchetype)

                        if !archetypeSuggestions.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(archetypeSuggestions, id: \.self) { suggestion in
                                        Button(suggestion) {
                                            opponentArchetype = suggestion
                                        }
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(.secondary.opacity(0.12), in: Capsule())
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    Section("Quick Details (Optional)") {
                        Toggle("Took Mulligan", isOn: $didMulligan)

                        Picker("Context", selection: $context) {
                            ForEach(MatchContext.allCases) { ctx in
                                Label(ctx.displayName, systemImage: ctx.systemImage).tag(ctx)
                            }
                        }

                        HStack {
                            Picker("Session / Event", selection: $selectedSessionID) {
                                Text("None (Standalone)").tag(UUID?.none)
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
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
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

                        TextField("Notes (misplays, key turns, tech cards...)", text: $notes, axis: .vertical)
                            .lineLimit(2...5)
                    }
                }
            }
            .navigationTitle("Log Match")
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
                    .disabled(selectedDeck == nil)
                }
            }
            .alert("New Session / Tournament", isPresented: $showingNewSession) {
                TextField("Name (e.g. Friday Locals)", text: $newSessionName)
                TextField("Location / Store (optional)", text: $newSessionLocation)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let session = MatchSession(
                        name: newSessionName,
                        context: context,
                        location: newSessionLocation
                    )
                    modelContext.insert(session)
                    selectedSessionID = session.id
                }
            }
            .onAppear {
                if selectedDeckID == nil {
                    let initial = preselectedDeck ?? decks.first
                    selectedDeckID = initial?.id
                    deckVersionNumber = initial?.currentVersionNumber ?? 1
                }
                if selectedSessionID == nil, let preselectedSession {
                    selectedSessionID = preselectedSession.id
                    context = preselectedSession.context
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
            // Replace oldest selection smoothly
            if let first = GundamColor.allCases.first(where: { opponentColors.contains($0) }) {
                opponentColors.remove(first)
            }
            opponentColors.insert(color)
        }
    }

    private func saveMatch() {
        guard let deck = selectedDeck else { return }
        let orderedColors = GundamColor.allCases.filter { opponentColors.contains($0) }
        let record = MatchRecord(
            deck: deck,
            deckVersionNumber: deckVersionNumber,
            outcome: outcome,
            turnOrder: turnOrder,
            opponentColors: orderedColors,
            opponentArchetype: opponentArchetype.trimmingCharacters(in: .whitespacesAndNewlines),
            didMulligan: didMulligan,
            context: context,
            keyCardCode: keyCardCode,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            playedAt: Date(),
            session: selectedSession
        )
        modelContext.insert(record)
        deck.updatedAt = Date()
        dismiss()
    }
}
