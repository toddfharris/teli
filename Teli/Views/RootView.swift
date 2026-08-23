import SwiftUI
import SwiftData

struct RootView: View {
    /// The list the whole app is currently focused on. Shared across tabs so
    /// switching to Search after browsing Movies searches movies.
    @State private var list: MediaList = .tv

    var body: some View {
        TabView {
            Tab("Rankings", systemImage: "list.number") {
                RankedListView(list: $list)
            }
            Tab("Add", systemImage: "plus.circle") {
                SearchView(list: $list)
            }
            Tab("Watchlist", systemImage: "bookmark") {
                WatchlistView(list: $list)
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsView()
            }
        }
    }
}

/// A segmented control for choosing which list you're looking at.
struct ListPicker: View {
    @Binding var list: MediaList

    var body: some View {
        Picker("List", selection: $list) {
            ForEach(MediaList.allCases) { option in
                Text(option.displayName).tag(option)
            }
        }
        .pickerStyle(.segmented)
    }
}
