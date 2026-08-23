import SwiftUI
import SwiftData

/// Your ranked list for one category, best first.
struct RankedListView: View {
    @Environment(\.modelContext) private var context
    @Binding var list: MediaList

    @Query private var allEntries: [RankedEntry]

    @State private var filterText: String = ""
    @State private var sentimentFilter: Sentiment?
    @State private var reRankItem: MediaItem?

    init(list: Binding<MediaList>) {
        self._list = list
        // Sorting happens in `orderedEntries` because the global order is derived
        // from (sentiment, rankInBucket) and SwiftData can't sort on a computed
        // property.
        self._allEntries = Query(sort: \RankedEntry.rankInBucket, order: .forward)
    }

    /// Entries for the visible list in true global rank order.
    private var orderedEntries: [RankedEntry] {
        let inList = allEntries.filter { $0.listRaw == list.rawValue }
        let sorted = inList.sorted {
            if $0.sentiment.globalOrder != $1.sentiment.globalOrder {
                return $0.sentiment.globalOrder < $1.sentiment.globalOrder
            }
            return $0.rankInBucket < $1.rankInBucket
        }
        return sorted.filter { entry in
            let matchesSentiment = sentimentFilter == nil || entry.sentiment == sentimentFilter
            let matchesText = filterText.isEmpty
                || entry.title.localizedCaseInsensitiveContains(filterText)
                || (entry.item?.credit.localizedCaseInsensitiveContains(filterText) ?? false)
            return matchesSentiment && matchesText
        }
    }

    /// Positions are always relative to the unfiltered list, so filtering never
    /// renumbers your #1.
    private var positionsByID: [UUID: Int] {
        let unfiltered = allEntries
            .filter { $0.listRaw == list.rawValue }
            .sorted {
                if $0.sentiment.globalOrder != $1.sentiment.globalOrder {
                    return $0.sentiment.globalOrder < $1.sentiment.globalOrder
                }
                return $0.rankInBucket < $1.rankInBucket
            }
        return Dictionary(
            uniqueKeysWithValues: unfiltered.enumerated().map { ($0.element.id, $0.offset + 1) }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ListPicker(list: $list)
                    .padding(.horizontal)
                    .padding(.bottom, 8)

                if orderedEntries.isEmpty {
                    emptyState
                } else {
                    List {
                        Section {
                            bucketSummary
                        }
                        Section {
                            ForEach(orderedEntries) { entry in
                                NavigationLink {
                                    EntryDetailView(entry: entry, onReRank: { item in
                                        reRankItem = item
                                    })
                                } label: {
                                    RankedEntryRow(
                                        position: positionsByID[entry.id] ?? 0,
                                        entry: entry
                                    )
                                }
                            }
                            .onDelete(perform: delete)
                        }
                    }
                    .listStyle(.plain)
                    .searchable(text: $filterText, prompt: "Search your rankings")
                }
            }
            .navigationTitle("\(list.displayName) Rankings")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Show", selection: $sentimentFilter) {
                            Text("Everything").tag(Sentiment?.none)
                            ForEach(Sentiment.ranked) { option in
                                Text(option.displayName).tag(Sentiment?.some(option))
                            }
                        }
                    } label: {
                        Image(systemName: sentimentFilter == nil
                              ? "line.3.horizontal.decrease.circle"
                              : "line.3.horizontal.decrease.circle.fill")
                    }
                }
            }
            .sheet(item: $reRankItem) { item in
                RankFlowView(item: item, list: list)
            }
        }
    }

    @ViewBuilder
    private var bucketSummary: some View {
        let counts = Sentiment.ranked.map { sentiment in
            (sentiment, allEntries.filter { $0.listRaw == list.rawValue && $0.sentiment == sentiment }.count)
        }
        HStack {
            ForEach(counts, id: \.0) { sentiment, count in
                VStack(spacing: 2) {
                    Text("\(count)")
                        .font(.headline.monospacedDigit())
                    Text(sentiment.shortName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var emptyState: some View {
        VStack {
            Spacer()
            EmptyStateView(
                symbol: list.symbolName,
                title: filterText.isEmpty ? "Nothing ranked yet" : "No matches",
                message: filterText.isEmpty
                    ? "Head to Add to find something you've \(list.consumptionVerb) and rank it."
                    : "Nothing in your \(list.displayName.lowercased()) list matches “\(filterText)”."
            )
            Spacer()
        }
    }

    private func delete(at offsets: IndexSet) {
        let store = RankingStore(context: context)
        let targets = offsets.map { orderedEntries[$0] }
        for entry in targets {
            store.delete(entry)
        }
    }
}
