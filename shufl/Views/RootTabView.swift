import SwiftData
import SwiftUI

struct RootTabView: View {
    @Environment(LiveMatchEngine.self) private var liveMatch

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
                    PlayTabView()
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
    }
}

#Preview {
    RootTabView()
        .environment(CardCatalog())
        .environment(CardImageLoader())
        .environment(LiveMatchEngine())
        .modelContainer(for: [Deck.self, DeckEntry.self, DeckSnapshot.self, MatchSession.self, MatchRecord.self], inMemory: true)
}
