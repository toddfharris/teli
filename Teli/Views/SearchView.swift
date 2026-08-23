import SwiftUI
import SwiftData

/// Find something in the catalogue, then either rank it or save it for later.
struct SearchView: View {
    @Environment(\.modelContext) private var context
    @Binding var list: MediaList

    @State private var coordinator = SearchCoordinator()
    @State private var itemToRank: MediaItem?
    @State private var manualTitle: String = ""
    @State private var showingManualEntry = false
    @State private var showingImport = false
    @State private var confirmation: String?

    private var store: RankingStore { RankingStore(context: context) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ListPicker(list: $list)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                    .onChange(of: list) { _, _ in
                        coordinator.search(in: list)
                    }

                content
            }
            .navigationTitle("Add to \(list.displayName)")
            .searchable(
                text: $coordinator.query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: searchPrompt
            )
            .onChange(of: coordinator.query) { _, _ in
                coordinator.search(in: list)
            }
            .toolbar {
                // Always reachable, not just when there are results — otherwise
                // there's no way to add anything before a TMDB key is configured.
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showingImport = true
                        } label: {
                            Label("Import a list", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            manualTitle = coordinator.query
                            showingManualEntry = true
                        } label: {
                            Label("Add by hand", systemImage: "square.and.pencil")
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showingImport) {
                ImportView(list: list)
            }
            .alert("Add by hand", isPresented: $showingManualEntry) {
                TextField("Title", text: $manualTitle)
                Button("Cancel", role: .cancel) {}
                Button("Rank it") { addManualItem() }
            } message: {
                Text("Adds this title to \(list.displayName) without catalogue data.")
            }
            .sheet(item: $itemToRank) { item in
                RankFlowView(item: item, list: list)
            }
            .alert("Added", isPresented: .constant(confirmation != nil)) {
                Button("OK") { confirmation = nil }
            } message: {
                Text(confirmation ?? "")
            }
        }
    }

    private var searchPrompt: String {
        switch list {
        case .tv: return "Search TV shows"
        case .movies: return "Search movies"
        case .music: return "Search albums"
        }
    }

    @ViewBuilder
    private var content: some View {
        if coordinator.isSearching && coordinator.results.isEmpty {
            VStack {
                Spacer()
                ProgressView()
                Spacer()
            }
        } else if coordinator.results.isEmpty {
            emptyState
        } else {
            List {
                ForEach(coordinator.results) { result in
                    SearchResultRow(
                        result: result,
                        alreadyRanked: store.existingEntry(forExternalID: result.id, in: list) != nil
                    )
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button {
                            rank(result)
                        } label: {
                            Label("Rank", systemImage: "list.number")
                        }
                        .tint(.accentColor)
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            saveToWatchlist(result)
                        } label: {
                            Label("Later", systemImage: "bookmark")
                        }
                        .tint(.orange)
                    }
                    .onTapGesture { rank(result) }
                }

                Section {
                    Button {
                        manualTitle = coordinator.query
                        showingManualEntry = true
                    } label: {
                        Label("Can't find it? Add by hand", systemImage: "square.and.pencil")
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack {
            Spacer()
            if let message = coordinator.errorMessage {
                EmptyStateView(
                    symbol: coordinator.needsTMDBKey ? "key" : "magnifyingglass",
                    title: coordinator.needsTMDBKey ? "TMDB key needed" : "No results",
                    message: message
                )
            } else {
                EmptyStateView(
                    symbol: "magnifyingglass",
                    title: searchPrompt,
                    message: list == .music
                        ? "Album data comes from MusicBrainz — no key required."
                        : "Type at least two characters to search."
                )
            }
            Spacer()
        }
    }

    // MARK: - Actions

    /// Reuse an existing `MediaItem` for this external identity if we already have
    /// one — e.g. it was on the watchlist — so ranking doesn't create a duplicate.
    private func persistedItem(for result: SearchResult) -> MediaItem {
        if let existing = store.existingItem(forExternalID: result.id) {
            return existing
        }
        let item = result.makeItem()
        context.insert(item)
        return item
    }

    private func rank(_ result: SearchResult) {
        if let existing = store.existingEntry(forExternalID: result.id, in: list) {
            confirmation = "“\(existing.title)” is already ranked at \(existing.scoreText). Delete it from Rankings to re-rank."
            return
        }
        itemToRank = persistedItem(for: result)
    }

    private func saveToWatchlist(_ result: SearchResult) {
        let item = persistedItem(for: result)
        let watchlistItem = WatchlistItem(item: item, list: list)
        context.insert(watchlistItem)
        confirmation = "Saved “\(result.title)” for later."
    }

    private func addManualItem() {
        let trimmed = manualTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let result = SearchResult.manual(title: trimmed, year: nil, kind: list.primaryKind)
        let item = result.makeItem()
        context.insert(item)
        itemToRank = item
    }
}
