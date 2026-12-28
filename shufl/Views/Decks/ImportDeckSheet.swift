import SwiftData
import SwiftUI
import UIKit

struct ImportDeckSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    var targetDeck: Deck? = nil
    var onImported: ((Deck) -> Void)? = nil

    @State private var deckName = ""
    @State private var rawText = ""
    @State private var parsed = DeckImportResult(entries: [], unknownLines: [], suggestedName: nil)
    @State private var importSuccessCount = 0

    private var isReplacingExisting: Bool { targetDeck != nil }

    private var totalTokenCount: Int {
        parsed.entries.filter { $0.section == .tokenEX }.reduce(0) { $0 + $1.quantity }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isReplacingExisting {
                    Section("Deck Name") {
                        TextField(parsed.suggestedName ?? String(localized: "Imported Deck"), text: $deckName)
                    }
                } else if let targetDeck {
                    Section {
                        Label("Replaces cards in \"\(targetDeck.name)\" in place. A backup snapshot will be saved automatically and your chosen artwork variants will be preserved.", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    HStack {
                        Text("Paste card list (e.g. `4 GD01-001 Gundam`)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !rawText.isEmpty {
                            Button("Clear") {
                                rawText = ""
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        }
                        PasteButton(payloadType: String.self) { strings in
                            guard let clip = strings.first, !clip.isEmpty else { return }
                            rawText = clip
                            reparse()
                            if !isReplacingExisting && deckName.isEmpty, let name = parsed.suggestedName {
                                deckName = name
                            }
                        }
                        .labelStyle(.titleAndIcon)
                        .controlSize(.small)
                    }

                    ZStack(alignment: .topLeading) {
                        if rawText.isEmpty {
                            Text("4 GD01-001 Gundam\n4 GD01-088 Amuro Ray\n...")
                                .font(.footnote.monospaced())
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 4)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $rawText)
                            .font(.footnote.monospaced())
                            .frame(minHeight: 170)
                    }
                } header: {
                    Text("Deck List Text")
                }

                if !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section("Import Preview") {
                        LabeledContent("Main Deck Cards", value: "\(parsed.totalMainCount)")
                        if parsed.totalResourceCount > 0 {
                            LabeledContent("Resource Cards", value: "\(parsed.totalResourceCount)")
                        }
                        if totalTokenCount > 0 {
                            LabeledContent("Tokens & EX Cards", value: "\(totalTokenCount)")
                        }
                        LabeledContent("Matched Unique Cards", value: "\(parsed.entries.count)")

                        if !parsed.unknownLines.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(
                                    parsed.unknownLines.count == 1
                                        ? String(localized: "1 unrecognized line")
                                        : String(localized: "\(parsed.unknownLines.count) unrecognized lines"),
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                ForEach(Array(parsed.unknownLines.prefix(6).enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isReplacingExisting ? String(localized: "Replace Deck List") : String(localized: "Import Deck"))
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.success, trigger: importSuccessCount)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isReplacingExisting ? String(localized: "Replace") : String(localized: "Import")) {
                        performImport()
                    }
                    .fontWeight(.semibold)
                    .disabled(parsed.entries.isEmpty || !catalog.isLoaded)
                }
            }
            .onChange(of: rawText) { reparse() }
            .onChange(of: catalog.isLoaded) { reparse() }
        }
    }

    private func reparse() {
        guard catalog.isLoaded else {
            parsed = DeckImportResult(entries: [], unknownLines: [], suggestedName: nil)
            return
        }
        parsed = DeckListCodec.parse(rawText, cardLookup: { catalog.card(for: $0) })
    }

    private func performImport() {
        if let existingDeck = targetDeck {
            // Preserve previously chosen artwork variants per card code
            var preferredVariants: [String: String] = [:]
            for entry in existingDeck.safeEntries where preferredVariants[entry.cardCode] == nil {
                preferredVariants[entry.cardCode] = entry.variantID
            }
            if !existingDeck.safeEntries.isEmpty {
                _ = existingDeck.saveSnapshot(
                    label: String(localized: "Before Import"),
                    changeNote: String(localized: "Auto-backup before replacing deck list"),
                    in: modelContext
                )
            }
            for oldEntry in existingDeck.safeEntries {
                existingDeck.removeEntry(oldEntry, in: modelContext)
            }
            for item in parsed.entries {
                let variant = preferredVariants[item.card.code].map { item.card.variant(for: $0) } ?? item.card.defaultVariant
                existingDeck.addCard(
                    item.card,
                    variant: variant,
                    quantity: item.quantity,
                    section: item.section,
                    in: modelContext
                )
            }
            try? modelContext.save()
            importSuccessCount += 1
            dismiss()
            onImported?(existingDeck)
            return
        }

        let trimmed = deckName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? (parsed.suggestedName ?? String(localized: "Imported Deck")) : trimmed
        let deck = Deck(name: finalName)
        modelContext.insert(deck)

        for item in parsed.entries {
            deck.addCard(
                item.card,
                variant: item.card.defaultVariant,
                quantity: item.quantity,
                section: item.section,
                in: modelContext
            )
        }
        _ = deck.saveSnapshot(label: String(localized: "Initial Import"), changeNote: String(localized: "Imported from text list"), in: modelContext)
        try? modelContext.save()
        importSuccessCount += 1
        dismiss()
        onImported?(deck)
    }
}
