import SwiftData
import SwiftUI

struct GraphRAGAskSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(ShuflApiClient.self) private var apiClient
    @Environment(\.dismiss) private var dismiss

    var deck: Deck? = nil

    @State private var question = ""
    @State private var isLoading = false
    @State private var response: ApiAskResponse? = nil
    @State private var errorMessage: String? = nil
    @State private var inspectedCard: Card? = nil
    @State private var showingSettings = false

    private var deckColorNames: [String] {
        guard let deck else { return [] }
        return deck.activeColors(using: catalog).map(\.rawValue)
    }

    private var starterPrompts: [String] {
        if let deck {
            let colorsLabel = deckColorNames.isEmpty ? "" : " (\(deckColorNames.joined(separator: "/")))"
            return [
                String(localized: "What are the best synergies and Link Pilots for \(deck.name)\(colorsLabel)?"),
                String(localized: "Which cards counter Blocker or Repair Units in these colors?"),
                String(localized: "What early game Units or draw Commands complement this deck?"),
            ]
        }
        return [
            String(localized: "What cards synergize best with Hi-Nu Gundam (EX) [EB01-002]?"),
            String(localized: "Which cards counter Units with Blocker or Repair?"),
            String(localized: "Best Link Pilots for G Generation Units in Blue?"),
        ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let deck {
                        HStack(spacing: 8) {
                            Image(systemName: "square.stack.3d.up.fill")
                                .foregroundStyle(.tint)
                            Text("Scoped to \(deck.name)")
                                .font(.caption.weight(.semibold))
                            if !deckColorNames.isEmpty {
                                Text("· \(deckColorNames.joined(separator: " / "))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Ask the Gundam TCG Knowledge Graph")
                            .font(.headline)
                        TextField(
                            "Ask about combos, Link partners, counters, or deck upgrades...",
                            text: $question,
                            axis: .vertical
                        )
                        .lineLimit(2...5)
                        .padding(12)
                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        HStack {
                            Button {
                                Task { await submitQuestion() }
                            } label: {
                                HStack(spacing: 6) {
                                    if isLoading {
                                        ProgressView()
                                            .controlSize(.small)
                                    } else {
                                        Image(systemName: "sparkles")
                                    }
                                    Text(isLoading ? "Querying Graph..." : "Ask Graph AI")
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 || isLoading)
                        }
                    }

                    if response == nil && !isLoading {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Quick Ideas")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(starterPrompts, id: \.self) { prompt in
                                Button {
                                    question = prompt
                                    Task { await submitQuestion() }
                                } label: {
                                    HStack {
                                        Text(prompt)
                                            .font(.subheadline)
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                        Image(systemName: "arrow.up.right.circle")
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(12)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Could not reach Graph AI", systemImage: "wifi.exclamationmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Open Server Settings") {
                                showingSettings = true
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if let response {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Label("Verified Graph Answer", systemImage: "checkmark.seal.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.green)
                                Spacer()
                                Text(response.intent.replacingOccurrences(of: "_", with: " ").capitalized)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                            }

                            Text(LocalizedStringKey(response.answer))
                                .font(.subheadline)
                                .textSelection(.enabled)

                            if !response.citations.isEmpty {
                                Divider()
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Cited Cards (tap to inspect)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    WrappingChipLayout(spacing: 6, lineSpacing: 6) {
                                        ForEach(response.citations) { citation in
                                            Button {
                                                if let card = catalog.card(for: citation.code) {
                                                    inspectedCard = card
                                                }
                                            } label: {
                                                Text("\(citation.code) · \(citation.name)")
                                                    .font(.caption.weight(.medium))
                                                    .lineLimit(1)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 6)
                                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .padding()
            }
            .navigationTitle("Graph AI Strategist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Label("Server", systemImage: "gearshape")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(item: $inspectedCard) { card in
                CardDetailSheet(
                    card: card,
                    deckContext: deck.map { ($0, card.section) }
                )
            }
            .sheet(isPresented: $showingSettings) {
                ShuflApiSettingsSheet()
            }
        }
    }

    private func submitQuestion() async {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            response = try await apiClient.askGraphRAG(
                question: trimmed,
                deckColors: deckColorNames.isEmpty ? nil : deckColorNames
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

#Preview {
    GraphRAGAskSheet()
        .environment(CardCatalog())
        .environment(ShuflApiClient())
}
