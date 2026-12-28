import SwiftData
import SwiftUI

@main
struct shuflApp: App {
    @State private var catalog = CardCatalog(deferred: true)
    @State private var imageLoader = CardImageLoader()
    @State private var liveMatch = LiveMatchEngine()
    @State private var apiClient = ShuflApiClient()

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Deck.self,
            DeckEntry.self,
            DeckSnapshot.self,
            MatchSession.self,
            MatchRecord.self,
            MulliganTrainingSample.self,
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
                .environment(liveMatch)
                .environment(apiClient)
                .task {
                    await catalog.loadAsync()
                }
                .task {
                    await apiClient.checkHealth()
                }
        }
        .modelContainer(sharedModelContainer)
    }
}
