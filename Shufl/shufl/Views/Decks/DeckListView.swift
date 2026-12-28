import SwiftData
import SwiftUI
import UIKit

private enum DeckListSortOption: String, CaseIterable, Identifiable {
    case recentlyUpdated
    case nameAZ
    case winRate
    case legalFirst

    var id: String { rawValue }

    var localizedName: String {
        switch self {
        case .recentlyUpdated: String(localized: "Recently Updated")
        case .nameAZ: String(localized: "Name (A–Z)")
        case .winRate: String(localized: "Highest Win Rate")
        case .legalFirst: String(localized: "Tournament Legal First")
        }
    }
}

struct DeckListView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(ShuflApiClient.self) private var apiClient
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]

    @AppStorage("shufl.deckList.sortOption") private var sortOptionRaw: String = DeckListSortOption.recentlyUpdated.rawValue

    @State private var searchText = ""
    @State private var showingNewDeckAlert = false
    @State private var newDeckName = ""
    @State private var showingImportSheet = false
    @State private var showingStarterPicker = false
    @State private var autoOpenDeck: Deck? = nil
    @State private var deckPendingDelete: Deck? = nil
    @State private var deckPendingRename: Deck? = nil
    @State private var renameText = ""
    @State private var deckToLogMatch: Deck? = nil
    @State private var toastMessage: String? = nil
    @State private var successHapticCount = 0
    @State private var showingGraphAskSheet = false
    @State private var showingServerSettings = false

    private var sortOption: DeckListSortOption {
        DeckListSortOption(rawValue: sortOptionRaw) ?? .recentlyUpdated
    }

    private var displayedDecks: [Deck] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [Deck] = trimmed.isEmpty
            ? decks
            : decks.filter {
                $0.name.localizedCaseInsensitiveContains(trimmed)
                    || $0.notes.localizedCaseInsensitiveContains(trimmed)
            }

        switch sortOption {
        case .recentlyUpdated:
            return filtered.sorted { $0.updatedAt > $1.updatedAt }
        case .nameAZ:
            return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .winRate:
            return filtered.sorted { lhs, rhs in
                let lSplit = MatchAnalytics.split(lhs.safeMatches.map(\.analyticsSnapshot))
                let rSplit = MatchAnalytics.split(rhs.safeMatches.map(\.analyticsSnapshot))
                if (lSplit.total > 0) != (rSplit.total > 0) { return lSplit.total > 0 }
                if abs(lSplit.winRate - rSplit.winRate) > 0.001 { return lSplit.winRate > rSplit.winRate }
                return lhs.updatedAt > rhs.updatedAt
            }
        case .legalFirst:
            return filtered.sorted { lhs, rhs in
                let lLegal = catalog.isLoaded && DeckValidator.validate(entries: lhs.resolvedEntries(using: catalog)).isTournamentLegal
                let rLegal = catalog.isLoaded && DeckValidator.validate(entries: rhs.resolvedEntries(using: catalog)).isTournamentLegal
                if lLegal != rLegal { return lLegal }
                return lhs.updatedAt > rhs.updatedAt
            }
        }
    }

    var body: some View {
        Group {
            if let error = catalog.loadError {
                ContentUnavailableView(
                    "Catalog Unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else if decks.isEmpty {
                ContentUnavailableView {
                    Label("Build Your First Deck", systemImage: "square.stack.3d.up")
                } description: {
                    Text("Start quickly from an official Starter Set, build from scratch, or import a text list.")
                } actions: {
                    VStack(spacing: 10) {
                        Button {
                            showingStarterPicker = true
                        } label: {
                            Label("Start from a Starter Set", systemImage: "sparkles")
                                .frame(minWidth: 220)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!catalog.isLoaded)

                        HStack(spacing: 12) {
                            Button("Build from Scratch") {
                                newDeckName = ""
                                showingNewDeckAlert = true
                            }
                            .buttonStyle(.bordered)

                            Button("Import List") {
                                showingImportSheet = true
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            } else if displayedDecks.isEmpty {
                ContentUnavailableView {
                    Label("No Matching Decks", systemImage: "magnifyingglass")
                } description: {
                    Text("Try a different search term.")
                } actions: {
                    Button("Clear Search") {
                        searchText = ""
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                List {
                    ForEach(displayedDecks) { deck in
                        NavigationLink(value: deck) {
                            DeckRowCard(deck: deck)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                liveMatch.requestPlayLive(deckID: deck.id)
                            } label: {
                                Label("Play Live", systemImage: "play.circle.fill")
                            }
                            .tint(.blue)

                            Button {
                                deckToLogMatch = deck
                            } label: {
                                Label("Log Match", systemImage: "plus.circle")
                            }
                            .tint(.green)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                deckPendingDelete = deck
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
                        .contextMenu {
                            Button {
                                liveMatch.requestPlayLive(deckID: deck.id)
                            } label: {
                                Label("Play Live", systemImage: "play.circle.fill")
                            }
                            Button {
                                deckToLogMatch = deck
                            } label: {
                                Label("Log Match", systemImage: "plus.circle")
                            }
                            Button {
                                copyDeckList(deck)
                            } label: {
                                Label("Copy Deck List", systemImage: "doc.on.clipboard")
                            }
                            Button {
                                renameText = deck.name
                                deckPendingRename = deck
                            } label: {
                                Label("Rename Deck", systemImage: "pencil")
                            }
                            Button {
                                duplicateDeck(deck)
                            } label: {
                                Label("Duplicate", systemImage: "doc.on.doc")
                            }
                            Divider()
                            Button(role: .destructive) {
                                deckPendingDelete = deck
                            } label: {
                                Label("Delete Deck", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle("Decks")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            prompt: Text("Search decks...")
        )
        .navigationDestination(for: Deck.self) { deck in
            DeckWorkspaceView(deck: deck)
        }
        .navigationDestination(item: $autoOpenDeck) { deck in
            DeckWorkspaceView(deck: deck)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button {
                    showingGraphAskSheet = true
                } label: {
                    Label("Graph AI", systemImage: "sparkles")
                }

                Button {
                    showingServerSettings = true
                } label: {
                    Label(
                        "Server Settings",
                        systemImage: apiClient.connectionState.isConnected
                            ? "antenna.radiowaves.left.and.right"
                            : "gearshape"
                    )
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if decks.count >= 2 {
                    Menu {
                        Picker("Sort Decks", selection: $sortOptionRaw) {
                            ForEach(DeckListSortOption.allCases) { option in
                                Text(option.localizedName).tag(option.rawValue)
                            }
                        }
                    } label: {
                        Label("Sort Decks", systemImage: "arrow.up.arrow.down")
                    }
                }

                Button {
                    showingImportSheet = true
                } label: {
                    Label("Import Deck", systemImage: "square.and.arrow.down")
                }

                Menu {
                    Button {
                        newDeckName = ""
                        showingNewDeckAlert = true
                    } label: {
                        Label("Build from Scratch", systemImage: "plus")
                    }
                    Button {
                        showingStarterPicker = true
                    } label: {
                        Label("Start from Starter Set", systemImage: "sparkles")
                    }
                    .disabled(!catalog.isLoaded)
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
            Text("Enter a name for your Gundam TCG deck (50 Main Deck cards, up to 2 colors).")
        }
        .sheet(isPresented: $showingGraphAskSheet) {
            GraphRAGAskSheet()
        }
        .sheet(isPresented: $showingServerSettings) {
            ShuflApiSettingsSheet()
        }
        .sheet(isPresented: $showingImportSheet) {
            ImportDeckSheet { imported in
                autoOpenDeck = imported
            }
        }
        .sheet(isPresented: $showingStarterPicker) {
            StarterDeckQuickStartSheet { created in
                autoOpenDeck = created
            }
        }
        .sheet(item: $deckToLogMatch) { deck in
            QuickLogMatchSheet(preselectedDeck: deck)
        }
        .alert(
            "Rename Deck",
            isPresented: Binding(
                get: { deckPendingRename != nil },
                set: { if !$0 { deckPendingRename = nil } }
            )
        ) {
            TextField("Deck Name", text: $renameText)
            Button("Cancel", role: .cancel) { deckPendingRename = nil }
            Button("Save") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if let target = deckPendingRename, !trimmed.isEmpty {
                    target.name = trimmed
                    target.updatedAt = Date()
                    try? modelContext.save()
                }
                deckPendingRename = nil
            }
        }
        .confirmationDialog(
            "Delete \"\(deckPendingDelete?.name ?? "Deck")\"?",
            isPresented: Binding(
                get: { deckPendingDelete != nil },
                set: { if !$0 { deckPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Deck", role: .destructive) {
                if let target = deckPendingDelete {
                    modelContext.delete(target)
                    try? modelContext.save()
                }
                deckPendingDelete = nil
            }
            Button("Cancel", role: .cancel) {
                deckPendingDelete = nil
            }
        } message: {
            Text("This deletes the deck and its saved versions. Logged matches will remain in Matches.")
        }
        .sensoryFeedback(.success, trigger: successHapticCount)
        .overlay(alignment: .bottom) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.bottom, 14)
                    .task(id: toastMessage) {
                        try? await Task.sleep(for: .seconds(2))
                        self.toastMessage = nil
                    }
            }
        }
    }

    private func createDeck(named rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let deck = Deck(name: trimmed.isEmpty ? String(localized: "My Gundam Deck") : trimmed)
        modelContext.insert(deck)
        try? modelContext.save()
        autoOpenDeck = deck
    }

    private func copyDeckList(_ deck: Deck) {
        let resolved = deck.resolvedEntries(using: catalog)
        UIPasteboard.general.string = DeckListCodec.exportText(deckName: deck.name, entries: resolved)
        successHapticCount += 1
        toastMessage = String(localized: "Deck list copied to clipboard")
    }

    private func duplicateDeck(_ source: Deck) {
        let copy = Deck(
            name: String(localized: "\(source.name) Copy"),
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
                section: entry.section
            )
            modelContext.insert(newEntry)
            newEntry.deck = copy
        }
        try? modelContext.save()
        successHapticCount += 1
        toastMessage = String(localized: "Deck duplicated")
    }
}

private struct DeckRowCard: View {
    @Environment(CardCatalog.self) private var catalog

    let deck: Deck

    @State private var cachedValidation: DeckValidationReport?
    @State private var cachedMatchSplit: RecordSplit = RecordSplit(wins: 0, losses: 0, draws: 0)
    @State private var cachedCoverImageName: String?

    private var rowCacheKey: String {
        "\(deck.updatedAt.timeIntervalSince1970)|\(deck.safeMatches.count)|\(deck.coverCardCode ?? "")|\(deck.coverVariantID ?? "")|\(catalog.isLoaded)"
    }

    var body: some View {
        let isLoaded = catalog.isLoaded
        let validation = cachedValidation
        let matchSplit = cachedMatchSplit

        HStack(spacing: 12) {
            if isLoaded, let imageName = cachedCoverImageName {
                CardArtworkView(imageName: imageName, size: .thumbnail, cornerRadius: 8)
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

                if isLoaded, let validation {
                    HStack(spacing: 6) {
                        ColorPipStack(colors: validation.distinctColors, pipSize: 11)
                        Text("\(validation.mainDeckCount)/50")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(validation.mainDeckCount == 50 ? Color.primary : Color.orange)
                            .lineLimit(1)
                        if validation.resourceDeckCount > 0 {
                            Text("· \(validation.resourceDeckCount) Res")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        ValidityBadge(report: validation)
                            .layoutPriority(1)
                    }
                } else {
                    Text("\(deck.totalCount(in: .main))/50 cards")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if matchSplit.total > 0 {
                    HStack(spacing: 8) {
                        Label(matchSplit.recordString, systemImage: "flag.checkered")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(matchSplit.winRate.percentFormatted)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(matchSplit.winRate >= 0.5 ? .green : .red)
                        Text(
                            matchSplit.total == 1
                                ? String(localized: "(1 game)")
                                : String(localized: "(\(matchSplit.total) games)")
                        )
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .task(id: rowCacheKey) {
            if catalog.isLoaded {
                let resolved = deck.resolvedEntries(using: catalog)
                cachedValidation = DeckValidator.validate(entries: resolved)
                cachedCoverImageName = deck.effectiveCover(using: catalog)?.1.imageName
            }
            cachedMatchSplit = MatchAnalytics.split(deck.safeMatches.map(\.analyticsSnapshot))
        }
    }
}

#Preview {
    NavigationStack {
        DeckListView()
    }
    .environment(CardCatalog())
    .environment(CardImageLoader())
    .environment(LiveMatchEngine())
    .modelContainer(for: [Deck.self, DeckEntry.self, DeckSnapshot.self, MatchSession.self, MatchRecord.self], inMemory: true)
}

private struct StarterDeckQuickStartSheet: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let onCreated: (Deck) -> Void

    private struct StarterSetOption: Identifiable {
        let setCode: String
        let headlineCard: Card
        let mainCards: [Card]
        let colors: [GundamColor]
        var id: String { setCode }
    }

    private var starterOptions: [StarterSetOption] {
        let stSets = catalog.allSets.filter { $0.hasPrefix("ST") }.sorted()
        return stSets.compactMap { setCode in
            let cards = catalog.cards
                .filter { $0.setCode == setCode && $0.section == .main }
                .sorted { $0.code < $1.code }
            guard let first = cards.first else { return nil }
            let colorSet = Set(cards.compactMap(\.color))
            let colors = GundamColor.allCases.filter { colorSet.contains($0) }
            return StarterSetOption(setCode: setCode, headlineCard: first, mainCards: cards, colors: colors)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Pick any Starter Set to pre-load a 50-card template. Copies are evenly distributed — adjust quantities to match your physical box.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Official Starter Sets") {
                    ForEach(starterOptions) { option in
                        Button {
                            createStarterDeck(from: option)
                        } label: {
                            HStack(spacing: 12) {
                                CardArtworkView(
                                    imageName: option.headlineCard.defaultVariant.imageName,
                                    size: .thumbnail,
                                    cornerRadius: 6
                                )
                                .frame(width: 44)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(option.setCode)
                                            .font(.caption.weight(.bold).monospaced())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                                            .foregroundStyle(Color.accentColor)
                                        ColorPipStack(colors: option.colors, pipSize: 10)
                                    }
                                    Text(option.headlineCard.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(option.mainCards.count) unique cards · 50-card Starter template")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Start from Starter Set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func createStarterDeck(from option: StarterSetOption) {
        let deck = Deck(name: "\(option.setCode) · \(option.headlineCard.name)")
        modelContext.insert(deck)

        var remaining = 50
        let sorted = option.mainCards.sorted { lhs, rhs in
            if lhs.primaryType.sortOrder != rhs.primaryType.sortOrder {
                return lhs.primaryType.sortOrder < rhs.primaryType.sortOrder
            }
            return lhs.code < rhs.code
        }
        let targetPerCard = max(2, min(4, 50 / max(sorted.count, 1)))
        for card in sorted {
            guard remaining > 0 else { break }
            let qty = min(targetPerCard, min(4, remaining))
            deck.addCard(card, variant: card.defaultVariant, quantity: qty, section: .main, in: modelContext)
            remaining -= qty
        }
        if remaining > 0 {
            for card in sorted {
                guard remaining > 0 else { break }
                let existing = deck.totalQuantity(for: card.code, in: .main)
                let addable = min(4 - existing, remaining)
                if addable > 0 {
                    deck.addCard(card, variant: card.defaultVariant, quantity: addable, section: .main, in: modelContext)
                    remaining -= addable
                }
            }
        }
        deck.coverCardCode = option.headlineCard.code
        deck.coverVariantID = option.headlineCard.defaultVariant.id
        _ = deck.saveSnapshot(label: String(localized: "Starter Template"), changeNote: String(localized: "Created from \(option.setCode)"), in: modelContext)
        dismiss()
        onCreated(deck)
    }
}
