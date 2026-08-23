import SwiftUI
import SwiftData

/// Things you've saved but haven't got to yet.
struct WatchlistView: View {
    @Environment(\.modelContext) private var context
    @Binding var list: MediaList

    @Query(sort: \WatchlistItem.createdAt, order: .reverse)
    private var allSaved: [WatchlistItem]

    @State private var itemToRank: MediaItem?

    /// The watchlist row to delete once ranking completes. Held rather than
    /// deleted up front, so cancelling the ranking flow doesn't lose the save.
    @State private var pendingRemoval: WatchlistItem?

    private var saved: [WatchlistItem] {
        allSaved
            .filter { $0.listRaw == list.rawValue }
            .sorted {
                if $0.priority != $1.priority { return $0.priority > $1.priority }
                return $0.createdAt > $1.createdAt
            }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ListPicker(list: $list)
                    .padding(.horizontal)
                    .padding(.bottom, 8)

                if saved.isEmpty {
                    VStack {
                        Spacer()
                        EmptyStateView(
                            symbol: "bookmark",
                            title: "Nothing saved",
                            message: "Swipe right on a search result to save it for later."
                        )
                        Spacer()
                    }
                } else {
                    List {
                        ForEach(saved) { row in
                            watchlistRow(row)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("\(list.displayName) Watchlist")
            .sheet(item: $itemToRank) { item in
                RankFlowView(item: item, list: list) { _ in
                    // Ranked successfully, so it's no longer "for later".
                    if let pendingRemoval {
                        context.delete(pendingRemoval)
                    }
                    pendingRemoval = nil
                }
                .onDisappear {
                    // Flow was cancelled — keep the watchlist entry.
                    pendingRemoval = nil
                }
            }
        }
    }

    @ViewBuilder
    private func watchlistRow(_ row: WatchlistItem) -> some View {
        HStack(spacing: 12) {
            ArtworkView(url: row.item?.artworkURL, kind: row.item?.kind ?? .tvShow)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.item?.title ?? "Unknown")
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if let subtitle = row.item?.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !row.note.isEmpty {
                    Text(row.note)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if row.isStarred {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
                    .font(.caption)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                promote(row)
            } label: {
                Label("Rank", systemImage: "list.number")
            }
            .tint(.accentColor)

            Button(role: .destructive) {
                context.delete(row)
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                row.priority = row.isStarred ? 0 : 1
            } label: {
                Label("Star", systemImage: row.isStarred ? "star.slash" : "star")
            }
            .tint(.yellow)
        }
    }

    /// Move something off the watchlist and into the ranking flow.
    private func promote(_ row: WatchlistItem) {
        guard let item = row.item else { return }
        pendingRemoval = row
        itemToRank = item
    }
}
