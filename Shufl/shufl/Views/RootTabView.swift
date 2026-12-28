import SwiftData
import SwiftUI

struct RootTabView: View {
    @Environment(CardCatalog.self) private var catalog
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    enum AppTab: Hashable {
        case decks
        case play
        case matches
        case cards
    }

    @State private var selectedTab: AppTab = .decks
    @State private var didAttemptLiveRestore = false

    private var shouldRunTimerLoop: Bool {
        liveMatch.isMatchActive && liveMatch.isTimerRunning && scenePhase == .active
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Decks", systemImage: "square.stack.3d.up.fill", value: AppTab.decks) {
                NavigationStack {
                    DeckListView()
                }
            }

            Tab("Play", systemImage: "play.circle.fill", value: AppTab.play) {
                NavigationStack {
                    PlayTabView(onSwitchTab: { selectedTab = $0 })
                }
            }
            .badge(liveMatch.isMatchActive ? Text("LIVE") : nil)

            Tab("Matches", systemImage: "chart.line.uptrend.xyaxis", value: AppTab.matches) {
                NavigationStack {
                    MatchesHubView()
                }
            }

            Tab("Cards", systemImage: "rectangle.grid.3x2.fill", value: AppTab.cards) {
                NavigationStack {
                    CardCatalogView()
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .onChange(of: liveMatch.shouldSwitchToPlayTab) {
            if liveMatch.shouldSwitchToPlayTab {
                selectedTab = .play
                liveMatch.shouldSwitchToPlayTab = false
            }
        }
        // Keep wall-clock round timer ticking ONLY when active, running, and foregrounded
        .task(id: shouldRunTimerLoop) {
            guard shouldRunTimerLoop else { return }
            liveMatch.reconcileTimer()
            while !Task.isCancelled && liveMatch.isMatchActive && liveMatch.isTimerRunning {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled && liveMatch.isMatchActive && liveMatch.isTimerRunning {
                    liveMatch.reconcileTimer()
                }
            }
        }
        .task(id: catalog.isLoaded) {
            guard catalog.isLoaded, !didAttemptLiveRestore else { return }
            didAttemptLiveRestore = true
            if liveMatch.restorePersistedMatchIfNeeded(using: catalog) {
                selectedTab = .play
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                if liveMatch.isMatchActive {
                    liveMatch.reconcileTimer()
                }
            } else if scenePhase == .inactive || scenePhase == .background {
                if liveMatch.isMatchActive {
                    liveMatch.persistState()
                }
                if modelContext.hasChanges {
                    try? modelContext.save()
                }
            }
        }
    }
}

#Preview {
    RootTabView()
        .environment(CardCatalog())
        .environment(CardImageLoader())
        .environment(LiveMatchEngine())
        .environment(ShuflApiClient())
        .modelContainer(for: [Deck.self, DeckEntry.self, DeckSnapshot.self, MatchSession.self, MatchRecord.self], inMemory: true)
}
