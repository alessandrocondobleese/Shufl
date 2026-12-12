import SwiftData
import SwiftUI

@main
struct shuflApp: App {
    @State private var catalog = CardCatalog()
    @State private var imageLoader = CardImageLoader()

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Deck.self,
            DeckEntry.self,
            DeckSnapshot.self,
            MatchSession.self,
            MatchRecord.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(catalog)
                .environment(imageLoader)
        }
        .modelContainer(sharedModelContainer)
    }
}
