import SwiftData
import SwiftUI

struct RootTabView: View {
    @Environment(LiveMatchEngine.self) private var liveMatch
    @Environment(\.scenePhase) private var scenePhase

    enum AppTab: Hashable {
        case decks
        case play
        case matches
        case cards
    }

    @State private var selectedTab: AppTab = .decks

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
        // Keep wall-clock round timer ticking accurately across ALL tabs and after backgrounding
        .task(id: liveMatch.isMatchActive) {
            guard liveMatch.isMatchActive else { return }
            liveMatch.reconcileTimer()
            while !Task.isCancelled && liveMatch.isMatchActive {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled && liveMatch.isMatchActive {
                    liveMatch.reconcileTimer()
                }
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active && liveMatch.isMatchActive {
                liveMatch.reconcileTimer()
            }
        }
    }
}

#Preview {
    RootTabView()
        .environment(CardCatalog())
        .environment(CardImageLoader())
        .environment(LiveMatchEngine())
        .modelContainer(for: [Deck.self, DeckEntry.self, DeckSnapshot.self, MatchSession.self, MatchRecord.self], inMemory: true)
}
