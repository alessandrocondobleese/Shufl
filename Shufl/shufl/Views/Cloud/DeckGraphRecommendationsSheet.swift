import SwiftData
import SwiftUI

struct DeckGraphRecommendationsSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(ShuflApiClient.self) private var apiClient
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let deck: Deck

    @State private var isLoading = true
    @State private var result: ApiDeckRecommendResponse? = nil
    @State private var errorMessage: String? = nil
    @State private var inspectedCard: Card? = nil
    @State private var toastMessage: String? = nil
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            ZStack {
                if isLoading {
                    ProgressView("Analyzing Graph Synergies & Meta...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ContentUnavailableView {
                        Label("Recommendations Unavailable", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        HStack(spacing: 10) {
                            Button("Retry") {
                                Task { await loadRecommendations() }
                            }
                            .buttonStyle(.borderedProminent)

                            Button("Server Settings") {
                                showingSettings = true
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                } else if let result {
                    List {
                        if let arch = result.matchedArchetype {
                            Section("Detected Archetype") {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(arch.name)
                                        .font(.headline)
                                    HStack(spacing: 8) {
                                        if let style = arch.playstyle {
                                            CardBadgePill(label: style, tint: .blue)
                                        }
                                        if let share = arch.metaShare {
                                            Text("Meta \(Int(share * 100))%")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }

                        Section("Top Graph + Meta Additions") {
                            if result.recommendations.isEmpty {
                                Text("Add a few cards to your Main Deck first to unlock graph recommendations.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(result.recommendations) { rec in
                                    recommendationRow(rec)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView("Analyzing Graph Synergies & Meta...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Graph Recommendations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .overlay(alignment: .bottom) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: Capsule())
                        .padding(.bottom, 12)
                        .task(id: toastMessage) {
                            try? await Task.sleep(for: .seconds(1.8))
                            self.toastMessage = nil
                        }
                }
            }
            .sheet(item: $inspectedCard) { card in
                CardDetailSheet(card: card, deckContext: (deck, card.section))
            }
            .sheet(isPresented: $showingSettings) {
                ShuflApiSettingsSheet()
            }
        }
        .task {
            await loadRecommendations()
        }
    }

    @ViewBuilder
    private func recommendationRow(_ rec: ApiDeckRecommendation) -> some View {
        let localCard = catalog.card(for: rec.code)
        let currentQty = deck.totalQuantity(for: rec.code, in: .main)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Button {
                    if let localCard { inspectedCard = localCard }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(rec.name)
                                .font(.subheadline.weight(.semibold))
                            if let slot = rec.archetypeSlot {
                                CardBadgePill(label: slot.uppercased(), tint: slotTint(slot))
                            }
                        }
                        Text("\(rec.code) · Lv.\(rec.level) · Cost \(rec.cost) · Score \(Int(rec.totalScore * 100))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                if let localCard {
                    HStack(spacing: 6) {
                        Button {
                            deck.addCard(localCard, quantity: 1, section: .main, in: modelContext)
                            toastMessage = String(localized: "Added 1× \(localCard.name)")
                        } label: {
                            Text("+1")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.bordered)
                        .disabled(currentQty >= DeckValidationReport.maxCopiesPerCardCode)

                        if currentQty == 0 {
                            Button {
                                deck.addCard(localCard, quantity: 4, section: .main, in: modelContext)
                                toastMessage = String(localized: "Added 4× \(localCard.name)")
                            } label: {
                                Text("4×")
                                    .font(.caption.weight(.bold))
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }

            if !rec.reasons.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(rec.reasons.prefix(2), id: \.self) { reason in
                        Text("• \(reason)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func slotTint(_ slot: String) -> Color {
        switch slot.lowercased() {
        case "core": .green
        case "staple": .blue
        case "flex": .orange
        default: .purple
        }
    }

    private func loadRecommendations() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            result = try await apiClient.fetchDeckRecommendations(deck: deck, catalog: catalog)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    DeckGraphRecommendationsSheet(deck: Deck(name: "Preview Deck"))
        .environment(CardCatalog())
        .environment(ShuflApiClient())
        .modelContainer(for: [Deck.self, DeckEntry.self], inMemory: true)
}
