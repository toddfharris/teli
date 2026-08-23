import SwiftUI
import SwiftData

@main
struct TeliApp: App {

    /// One local store, no account, no network dependency for anything except
    /// catalogue search. Adding CloudKit or a server later means changing this
    /// configuration, not the model layer.
    let container: ModelContainer = {
        let schema = Schema([
            MediaItem.self,
            RankedEntry.self,
            ComparisonRecord.self,
            WatchlistItem.self,
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Couldn't open the Teli store: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}
