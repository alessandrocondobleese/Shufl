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

    @State private var outcome: MatchOutcome = .win
    @State private var didMulligan: Bool = false
    @State private var opponentColors: Set<GundamColor> = []
    @State private var opponentArchetype: String = ""
    @State private var context: MatchContext = .locals
    @State private var selectedSessionID: UUID? = nil
    @State private var keyCardCode: String? = nil
    @State private var notes: String = ""
    @State private var showingDiscardConfirm = false

    private var linkedDeck: Deck? {
        guard let id = liveMatch.selectedDeckID else { return nil }
        return decks.first(where: { $0.id == id })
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
        return Array(unique.prefix(6))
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
                        }
                    }
                    .padding(.vertical, 2)

                    if let deck = linkedDeck {
                        LabeledContent("Deck", value: "\(deck.name) (v\(liveMatch.selectedDeckVersion))")
                    }
                    LabeledContent("Turn Order", value: liveMatch.goingFirst ? "Going 1st" : "Going 2nd (EX)")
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

                    TextField("Opponent deck / archetype", text: $opponentArchetype)

                    if !archetypeSuggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(archetypeSuggestions, id: \.self) { suggestion in
                                    Button(suggestion) {
                                        opponentArchetype = suggestion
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

                Section("Details") {
                    Picker("Context", selection: $context) {
                        ForEach(MatchContext.allCases) { ctx in
                            Label(ctx.displayName, systemImage: ctx.systemImage).tag(ctx)
                        }
                    }

                    if !sessions.isEmpty {
                        Picker("Session / Event", selection: $selectedSessionID) {
                            Text("None").tag(UUID?.none)
                            ForEach(sessions) { session in
                                Text(session.displayName).tag(Optional(session.id))
                            }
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

                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section {
                    Button(role: .destructive) {
                        showingDiscardConfirm = true
                    } label: {
                        Text("End Without Saving")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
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
                    .disabled(linkedDeck == nil)
                }
            }
            .confirmationDialog("End match without saving?", isPresented: $showingDiscardConfirm, titleVisibility: .visible) {
                Button("Discard Match", role: .destructive) {
                    liveMatch.endAndResetMatch()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear {
                didMulligan = liveMatch.didMulligan
                opponentColors = Set(liveMatch.opponentColors)
                opponentArchetype = liveMatch.opponentArchetype
                notes = liveMatch.generatedMatchNote
                if liveMatch.opponentBoard.shields == 0 && liveMatch.yourBoard.shields > 0 {
                    outcome = .win
                } else if liveMatch.yourBoard.shields == 0 && liveMatch.opponentBoard.shields > 0 {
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

    private func saveAndEnd() {
        if let deck = linkedDeck {
            let orderedColors = GundamColor.allCases.filter { opponentColors.contains($0) }
            let record = MatchRecord(
                deck: deck,
                deckVersionNumber: liveMatch.selectedDeckVersion,
                outcome: outcome,
                turnOrder: liveMatch.goingFirst ? .first : .second,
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
        }
        liveMatch.endAndResetMatch()
        dismiss()
    }
}
