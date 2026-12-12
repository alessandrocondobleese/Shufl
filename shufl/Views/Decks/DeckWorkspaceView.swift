import SwiftData
import SwiftUI
import UIKit

struct DeckWorkspaceView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let deck: Deck

    enum WorkspaceTab: String, CaseIterable, Identifiable {
        case builder = "Builder"
        case analytics = "Analytics"
        case simulator = "Simulator"
        case matches = "Matches"
        var id: String { rawValue }
    }

    @State private var selectedTab: WorkspaceTab = .builder
    @State private var showingVersionsSheet = false
    @State private var showingCoverPicker = false
    @State private var showingRenameAlert = false
    @State private var showingLogMatchSheet = false
    @State private var renameText = ""
    @State private var toastMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Workspace Section", selection: $selectedTab) {
                ForEach(WorkspaceTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            Group {
                switch selectedTab {
                case .builder:
                    DeckBuilderView(deck: deck)
                case .analytics:
                    DeckAnalyticsView(deck: deck)
                case .simulator:
                    HandSimulatorView(deck: deck)
                case .matches:
                    DeckMatchesTabView(deck: deck, onLogMatch: { showingLogMatchSheet = true })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(deck.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    liveMatch.requestPlayLive(deckID: deck.id)
                } label: {
                    Label("Play Live", systemImage: "play.circle.fill")
                }

                Button {
                    showingLogMatchSheet = true
                } label: {
                    Label("Log Match", systemImage: "plus.circle")
                }

                Menu {
                    Button {
                        showingVersionsSheet = true
                    } label: {
                        Label("Versions & Diff (v\(deck.currentVersionNumber))", systemImage: "clock.arrow.circlepath")
                    }

                    Button {
                        let resolved = deck.resolvedEntries(using: catalog)
                        let exported = DeckListCodec.exportText(deckName: deck.name, entries: resolved)
                        UIPasteboard.general.string = exported
                        toastMessage = "Deck list copied to clipboard"
                    } label: {
                        Label("Export List to Clipboard", systemImage: "doc.on.clipboard")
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
                        modelContext.delete(deck)
                        dismiss()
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
        .alert("Rename Deck", isPresented: $showingRenameAlert) {
            TextField("Deck Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    deck.name = trimmed
                    deck.updatedAt = Date()
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 14)
                    .task(id: toastMessage) {
                        try? await Task.sleep(for: .seconds(2))
                        self.toastMessage = nil
                    }
            }
        }
    }
}
