import SwiftData
import SwiftUI
import UIKit

struct ImportDeckSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var deckName = ""
    @State private var rawText = ""

    private var parsed: DeckImportResult {
        DeckListCodec.parse(rawText, cardLookup: { catalog.card(for: $0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Deck Name") {
                    TextField(parsed.suggestedName ?? "Imported Deck", text: $deckName)
                }

                Section {
                    HStack {
                        Text("Paste card list (e.g. `4 GD01-001 Gundam`)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            if let clip = UIPasteboard.general.string {
                                rawText = clip
                                if deckName.isEmpty, let name = DeckListCodec.parse(clip, cardLookup: { catalog.card(for: $0) }).suggestedName {
                                    deckName = name
                                }
                            }
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                                .font(.caption.weight(.semibold))
                        }
                    }

                    TextEditor(text: $rawText)
                        .font(.footnote.monospaced())
                        .frame(minHeight: 170)
                } header: {
                    Text("Deck List Text")
                }

                if !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section("Parse Preview") {
                        LabeledContent("Main Deck Cards", value: "\(parsed.totalMainCount)")
                        if parsed.totalResourceCount > 0 {
                            LabeledContent("Resource Cards", value: "\(parsed.totalResourceCount)")
                        }
                        LabeledContent("Matched Unique Cards", value: "\(parsed.entries.count)")

                        if !parsed.unknownLines.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("\(parsed.unknownLines.count) unrecognized line(s)", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                ForEach(parsed.unknownLines.prefix(6), id: \.self) { line in
                                    Text(line)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Import Deck")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Import") {
                        performImport()
                    }
                    .fontWeight(.semibold)
                    .disabled(parsed.entries.isEmpty)
                }
            }
        }
    }

    private func performImport() {
        let trimmed = deckName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? (parsed.suggestedName ?? "Imported Deck") : trimmed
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
        _ = deck.saveSnapshot(label: "Initial Import", changeNote: "Imported from text list", in: modelContext)
        dismiss()
    }
}
