import SwiftData
import SwiftUI

struct DeckListView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]

    @State private var showingNewDeckAlert = false
    @State private var newDeckName = ""
    @State private var showingImportSheet = false
    @State private var navigationPath = NavigationPath()

    var body: some View {
        Group {
            if decks.isEmpty {
                ContentUnavailableView {
                    Label("No Decks Yet", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Create a Gundam TCG deck from scratch or import a list from your clipboard.")
                } actions: {
                    HStack(spacing: 12) {
                        Button("New Deck") {
                            newDeckName = ""
                            showingNewDeckAlert = true
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Import List") {
                            showingImportSheet = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                List {
                    ForEach(decks) { deck in
                        NavigationLink(value: deck) {
                            DeckRowCard(deck: deck)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                modelContext.delete(deck)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }

                            Button {
                                duplicateDeck(deck)
                            } label: {
                                Label("Duplicate", systemImage: "doc.on.doc")
                            }
                            .tint(.blue)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Decks")
        .navigationDestination(for: Deck.self) { deck in
            DeckWorkspaceView(deck: deck)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showingImportSheet = true
                } label: {
                    Label("Import Deck", systemImage: "square.and.arrow.down")
                }

                Button {
                    newDeckName = ""
                    showingNewDeckAlert = true
                } label: {
                    Label("New Deck", systemImage: "plus")
                }
            }
        }
        .alert("New Deck", isPresented: $showingNewDeckAlert) {
            TextField("Deck Name", text: $newDeckName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                createDeck(named: newDeckName)
            }
        } message: {
            Text("Enter a name for your Gundam TCG deck.")
        }
        .sheet(isPresented: $showingImportSheet) {
            ImportDeckSheet()
        }
    }

    private func createDeck(named rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let deck = Deck(name: trimmed.isEmpty ? "Untitled Deck" : trimmed)
        modelContext.insert(deck)
    }

    private func duplicateDeck(_ source: Deck) {
        let copy = Deck(
            name: "\(source.name) Copy",
            notes: source.notes,
            coverCardCode: source.coverCardCode,
            coverVariantID: source.coverVariantID
        )
        modelContext.insert(copy)
        for entry in source.safeEntries {
            let newEntry = DeckEntry(
                cardCode: entry.cardCode,
                variantID: entry.variantID,
                quantity: entry.quantity,
                section: entry.section,
                deck: copy
            )
            modelContext.insert(newEntry)
            copy.entries?.append(newEntry)
        }
    }
}

private struct DeckRowCard: View {
    @Environment(CardCatalog.self) private var catalog

    let deck: Deck

    var body: some View {
        let resolved = deck.resolvedEntries(using: catalog)
        let validation = DeckValidator.validate(entries: resolved)
        let matchSnapshots = deck.safeMatches.map(\.analyticsSnapshot)
        let matchSplit = MatchAnalytics.split(matchSnapshots)

        HStack(spacing: 12) {
            if let cover = deck.effectiveCover(using: catalog) {
                CardArtworkView(imageName: cover.1.imageName, size: .thumbnail, cornerRadius: 8)
                    .frame(width: 52)
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.quaternary)
                    .overlay(Image(systemName: "square.stack.3d.up").foregroundStyle(.secondary))
                    .aspectRatio(63.0 / 88.0, contentMode: .fit)
                    .frame(width: 52)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(deck.name)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("v\(deck.currentVersionNumber)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.secondary.opacity(0.15), in: Capsule())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    ColorPipStack(colors: validation.distinctColors, pipSize: 11)
                    Text("\(validation.mainDeckCount)/50")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(validation.mainDeckCount == 50 ? Color.primary : Color.orange)
                    if validation.resourceDeckCount > 0 {
                        Text("· \(validation.resourceDeckCount) Res")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    ValidityBadge(report: validation)
                }

                if matchSplit.total > 0 {
                    HStack(spacing: 8) {
                        Label(matchSplit.recordString, systemImage: "flag.checkered")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(matchSplit.winRate.percentFormatted)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(matchSplit.winRate >= 0.5 ? .green : .red)
                        Text("(\(matchSplit.total) games)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    NavigationStack {
        DeckListView()
    }
    .environment(CardCatalog())
    .environment(CardImageLoader())
    .modelContainer(for: [Deck.self, DeckEntry.self, DeckSnapshot.self, MatchSession.self, MatchRecord.self], inMemory: true)
}
