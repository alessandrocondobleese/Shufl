import SwiftData
import SwiftUI

struct RootTabView: View {
    var body: some View {
        TabView {
            Tab("Decks", systemImage: "square.stack.3d.up.fill") {
                NavigationStack {
                    DeckListView()
                }
            }

            Tab("Matches", systemImage: "chart.line.uptrend.xyaxis") {
                NavigationStack {
                    MatchesHubView()
                }
            }

            Tab("Cards", systemImage: "rectangle.grid.3x2.fill") {
                NavigationStack {
                    CardCatalogView()
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
}

#Preview {
    RootTabView()
        .environment(CardCatalog())
        .environment(CardImageLoader())
        .modelContainer(for: [Deck.self, DeckEntry.self, DeckSnapshot.self, MatchSession.self, MatchRecord.self], inMemory: true)
}
