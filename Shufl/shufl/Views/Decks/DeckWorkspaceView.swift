import SwiftData
import SwiftUI
import UIKit

struct DeckWorkspaceView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(ShuflApiClient.self) private var apiClient
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let deck: Deck

    enum WorkspaceTab: String, CaseIterable, Identifiable {
        case builder = "Builder"
        case analytics = "Analytics"
        case simulator = "Simulator"
        case matches = "Matches"
        var id: String { rawValue }

        var localizedName: String {
            switch self {
            case .builder: String(localized: "Builder")
            case .analytics: String(localized: "Analytics")
            case .simulator: String(localized: "Simulator")
            case .matches: String(localized: "Matches")
            }
        }
    }

    @State private var selectedTab: WorkspaceTab = .builder
    @State private var visitedTabs: Set<WorkspaceTab> = [.builder]
    @State private var showingVersionsSheet = false
    @State private var showingCoverPicker = false
    @State private var showingNotesSheet = false
    @State private var showingReplaceImportSheet = false
    @State private var showingRenameAlert = false
    @State private var showingDeleteConfirm = false
    @State private var pendingDeletionOnDismiss = false
    @State private var showingLogMatchSheet = false
    @State private var renameText = ""
    @State private var toastMessage: String?
    @State private var cachedExportedDeckText: String = ""
    @State private var copyHapticCount = 0
    @State private var showingGraphAskSheet = false
    @State private var showingGraphRecommendations = false

    private var exportCacheKey: String {
        "\(deck.name)|\(deck.updatedAt.timeIntervalSince1970)|\(catalog.isLoaded)"
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Workspace Section", selection: $selectedTab) {
                ForEach(WorkspaceTab.allCases) { tab in
                    Text(tab.localizedName).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            ZStack {
                if visitedTabs.contains(.builder) {
                    DeckBuilderView(deck: deck, onOpenVersions: { showingVersionsSheet = true })
                        .opacity(selectedTab == .builder ? 1 : 0)
                        .allowsHitTesting(selectedTab == .builder)
                        .accessibilityHidden(selectedTab != .builder)
                }
                if visitedTabs.contains(.analytics) {
                    DeckAnalyticsView(deck: deck, onOpenBuilder: { selectedTab = .builder })
                        .opacity(selectedTab == .analytics ? 1 : 0)
                        .allowsHitTesting(selectedTab == .analytics)
                        .accessibilityHidden(selectedTab != .analytics)
                }
                if visitedTabs.contains(.simulator) {
                    HandSimulatorView(deck: deck, onOpenBuilder: { selectedTab = .builder })
                        .opacity(selectedTab == .simulator ? 1 : 0)
                        .allowsHitTesting(selectedTab == .simulator)
                        .accessibilityHidden(selectedTab != .simulator)
                }
                if visitedTabs.contains(.matches) {
                    DeckMatchesTabView(deck: deck, onLogMatch: { showingLogMatchSheet = true })
                        .opacity(selectedTab == .matches ? 1 : 0)
                        .allowsHitTesting(selectedTab == .matches)
                        .accessibilityHidden(selectedTab != .matches)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: selectedTab) {
            visitedTabs.insert(selectedTab)
        }
        .task(id: exportCacheKey) {
            let resolved = deck.resolvedEntries(using: catalog)
            cachedExportedDeckText = DeckListCodec.exportText(deckName: deck.name, entries: resolved)
        }
        .sensoryFeedback(.success, trigger: copyHapticCount)
        .navigationTitle(deck.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    liveMatch.requestPlayLive(deckID: deck.id)
                } label: {
                    Label("Play Live", systemImage: "play.circle.fill")
                }

                if selectedTab == .matches {
                    Button {
                        showingGraphAskSheet = true
                    } label: {
                        Label("Ask Graph AI", systemImage: "sparkles")
                    }

                    Button {
                        showingGraphRecommendations = true
                    } label: {
                        Label("Graph Recommendations", systemImage: "wand.and.stars")
                    }

                    Button {
                        Task {
                            do {
                                let res = try await apiClient.syncDeckToMeta(deck: deck, catalog: catalog)
                                copyHapticCount += 1
                                if let arch = res.matchedArchetype {
                                    toastMessage = String(localized: "Synced · \(arch.name)")
                                } else {
                                    toastMessage = String(localized: "Deck synced to ShuflApi")
                                }
                            } catch {
                                toastMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        Label("Sync Deck to ShuflApi", systemImage: "arrow.up.circle")
                    }

                    Divider()

                    Button {
                        showingLogMatchSheet = true
                    } label: {
                        Label("Log Match", systemImage: "plus.circle")
                    }
                }

                Menu {
                    Button {
                        showingGraphAskSheet = true
                    } label: {
                        Label("Ask Graph AI", systemImage: "sparkles")
                    }

                    Button {
                        showingGraphRecommendations = true
                    } label: {
                        Label("Graph Recommendations", systemImage: "wand.and.stars")
                    }

                    Button {
                        Task {
                            do {
                                let res = try await apiClient.syncDeckToMeta(deck: deck, catalog: catalog)
                                copyHapticCount += 1
                                if let arch = res.matchedArchetype {
                                    toastMessage = String(localized: "Synced · \(arch.name)")
                                } else {
                                    toastMessage = String(localized: "Deck synced to ShuflApi")
                                }
                            } catch {
                                toastMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        Label("Sync Deck to ShuflApi", systemImage: "arrow.up.circle")
                    }

                    Divider()

                    Button {
                        showingLogMatchSheet = true
                    } label: {
                        Label("Log Match", systemImage: "plus.circle")
                    }

                    Button {
                        showingVersionsSheet = true
                    } label: {
                        Label("Version History (v\(deck.currentVersionNumber))", systemImage: "clock.arrow.circlepath")
                    }

                    Button {
                        UIPasteboard.general.string = cachedExportedDeckText
                        copyHapticCount += 1
                        toastMessage = String(localized: "Deck list copied to clipboard")
                    } label: {
                        Label("Copy Deck List", systemImage: "doc.on.clipboard")
                    }

                    ShareLink(item: cachedExportedDeckText) {
                        Label("Share Deck List", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        showingReplaceImportSheet = true
                    } label: {
                        Label("Import / Replace List...", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        showingNotesSheet = true
                    } label: {
                        Label("Deck Notes", systemImage: "note.text")
                    }

                    Button {
                        showingCoverPicker = true
                    } label: {
                        Label("Change Cover Art", systemImage: "photo.on.rectangle.angled")
                    }

                    Button {
                        renameText = deck.name
                        showingRenameAlert = true
                    } label: {
                        Label("Rename Deck", systemImage: "pencil")
                    }

                    Divider()

                    Button(role: .destructive) {
                        showingDeleteConfirm = true
                    } label: {
                        Label("Delete Deck", systemImage: "trash")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingVersionsSheet) {
            DeckVersionsSheet(deck: deck)
        }
        .sheet(isPresented: $showingCoverPicker) {
            DeckCoverPickerSheet(deck: deck)
        }
        .sheet(isPresented: $showingLogMatchSheet) {
            QuickLogMatchSheet(preselectedDeck: deck)
        }
        .sheet(isPresented: $showingNotesSheet) {
            DeckNotesSheet(deck: deck)
        }
        .sheet(isPresented: $showingReplaceImportSheet) {
            ImportDeckSheet(targetDeck: deck) { _ in
                toastMessage = String(localized: "Deck list updated")
            }
        }
        .sheet(isPresented: $showingGraphAskSheet) {
            GraphRAGAskSheet(deck: deck)
        }
        .sheet(isPresented: $showingGraphRecommendations) {
            DeckGraphRecommendationsSheet(deck: deck)
        }
        .confirmationDialog(
            "Delete \"\(deck.name)\"?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Deck", role: .destructive) {
                pendingDeletionOnDismiss = true
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the deck and its saved versions. Logged matches will remain in Matches.")
        }
        .onDisappear {
            if pendingDeletionOnDismiss {
                pendingDeletionOnDismiss = false
                modelContext.delete(deck)
                try? modelContext.save()
            }
        }
        .alert("Rename Deck", isPresented: $showingRenameAlert) {
            TextField("Deck Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    deck.name = trimmed
                    deck.updatedAt = Date()
                    try? modelContext.save()
                }
            }
        }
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
}

private struct DeckNotesSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let deck: Deck
    @State private var notesText: String = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("Matchup tips, mulligan reminders, or cards to try for \(deck.name).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .padding(.top, 8)
                TextEditor(text: $notesText)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal)
                    .padding(.bottom)
            }
            .navigationTitle("Deck Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        deck.notes = notesText.trimmingCharacters(in: .whitespacesAndNewlines)
                        deck.updatedAt = Date()
                        try? modelContext.save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                notesText = deck.notes
            }
        }
    }
}
