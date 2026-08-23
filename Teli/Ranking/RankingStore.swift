import Foundation
import SwiftData

/// All reads and writes that touch ranking order.
///
/// Kept in one place so the invariants live together rather than being spread
/// across views. The invariants are:
///
/// 1. Within a (list, sentiment) bucket, `rankInBucket` is exactly `0..<count`
///    with no gaps or duplicates.
/// 2. Every entry's `score` is whatever `ScoreCalculator` says for its rank.
/// 3. Buckets are contiguous in the global order: all loved, then all fine, then
///    all disliked.
///
/// Any mutation goes through here and re-establishes them before returning.
struct RankingStore {
    let context: ModelContext

    // MARK: - Reads

    /// Entries in one bucket, best first.
    func bucket(_ list: MediaList, _ sentiment: Sentiment) -> [RankedEntry] {
        let listRaw = list.rawValue
        let sentimentRaw = sentiment.rawValue
        let descriptor = FetchDescriptor<RankedEntry>(
            predicate: #Predicate { $0.listRaw == listRaw && $0.sentimentRaw == sentimentRaw },
            sortBy: [SortDescriptor(\.rankInBucket, order: .forward)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Every entry in a list, in global rank order.
    func allEntries(in list: MediaList) -> [RankedEntry] {
        Sentiment.ranked.flatMap { bucket(list, $0) }
    }

    /// Total entries in a list.
    func count(in list: MediaList) -> Int {
        let listRaw = list.rawValue
        let descriptor = FetchDescriptor<RankedEntry>(
            predicate: #Predicate { $0.listRaw == listRaw }
        )
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    /// The existing entry for an item in a list, if it's already ranked.
    ///
    /// Filtered in memory rather than in the predicate: traversing an optional
    /// relationship inside `#Predicate` is unreliable, and a personal list is a
    /// few hundred rows at most.
    func existingEntry(forExternalID externalID: String, in list: MediaList) -> RankedEntry? {
        let listRaw = list.rawValue
        let descriptor = FetchDescriptor<RankedEntry>(
            predicate: #Predicate { $0.listRaw == listRaw }
        )
        let entries = (try? context.fetch(descriptor)) ?? []
        return entries.first { $0.item?.externalID == externalID }
    }

    /// An already-stored item matching this external identity, so we don't create
    /// duplicate `MediaItem` rows when something is watchlisted and then ranked.
    func existingItem(forExternalID externalID: String) -> MediaItem? {
        let descriptor = FetchDescriptor<MediaItem>(
            predicate: #Predicate { $0.externalID == externalID }
        )
        return (try? context.fetch(descriptor))?.first
    }

    // MARK: - Genre-aware comparison

    /// Minimum same-genre entries in a bucket before we start steering
    /// comparisons toward that genre. Below this, "apples to apples" isn't
    /// available often enough to be worth the extra questions.
    static let genreNarrowingThreshold = 8

    /// Indices within `bucket` that share a genre with `item`, or an empty set if
    /// there aren't enough of them to bother.
    ///
    /// Returning an empty set means the ranking session falls back to plain
    /// midpoint comparisons.
    func genrePreferredIndices(for item: MediaItem, in bucketEntries: [RankedEntry]) -> Set<Int> {
        guard !item.genres.isEmpty else { return [] }
        let itemGenres = Set(item.genres)
        var matches: Set<Int> = []
        for (index, entry) in bucketEntries.enumerated() {
            guard let entryGenres = entry.item?.genres, !entryGenres.isEmpty else { continue }
            if !itemGenres.isDisjoint(with: Set(entryGenres)) {
                matches.insert(index)
            }
        }
        return matches.count >= Self.genreNarrowingThreshold ? matches : []
    }

    // MARK: - Writes

    /// Insert a new entry at `index` within its bucket, then renumber and rescore.
    @discardableResult
    func insert(
        item: MediaItem,
        list: MediaList,
        sentiment: Sentiment,
        at index: Int,
        notes: String = "",
        consumedOn: Date? = nil
    ) -> RankedEntry {
        var entries = bucket(list, sentiment)
        let clamped = min(max(index, 0), entries.count)

        let entry = RankedEntry(
            item: item,
            list: list,
            sentiment: sentiment,
            rankInBucket: clamped,
            notes: notes,
            consumedOn: consumedOn
        )
        context.insert(entry)

        entries.insert(entry, at: clamped)
        renumberAndRescore(entries, sentiment: sentiment)
        return entry
    }

    /// Remove an entry and close the gap it leaves.
    func delete(_ entry: RankedEntry) {
        let list = entry.list
        let sentiment = entry.sentiment
        context.delete(entry)
        // Re-fetch so the deleted row is gone, then renumber what's left.
        let remaining = bucket(list, sentiment).filter { $0.id != entry.id }
        renumberAndRescore(remaining, sentiment: sentiment)
    }

    /// Move an entry to a new position inside its current bucket — used by
    /// drag-to-reorder, which is an escape hatch for when the comparisons landed
    /// somewhere you disagree with.
    func move(_ entry: RankedEntry, toIndex destination: Int) {
        var entries = bucket(entry.list, entry.sentiment)
        guard let current = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let target = min(max(destination, 0), entries.count - 1)
        guard target != current else { return }
        let moved = entries.remove(at: current)
        entries.insert(moved, at: target)
        renumberAndRescore(entries, sentiment: entry.sentiment)
    }

    /// Detach an entry from its bucket so it can be re-ranked from scratch.
    /// The entry is removed; the caller starts a fresh ranking flow for its item.
    func detachForReRank(_ entry: RankedEntry) -> MediaItem? {
        let item = entry.item
        delete(entry)
        return item
    }

    /// Record one head-to-head answer.
    func log(
        list: MediaList,
        winner: RankedEntry?,
        winnerTitle: String,
        loser: RankedEntry?,
        loserTitle: String,
        wasTie: Bool,
        wasGenreMatched: Bool
    ) {
        let record = ComparisonRecord(
            list: list,
            winnerEntryID: winner?.id,
            loserEntryID: loser?.id,
            winnerTitle: winnerTitle,
            loserTitle: loserTitle,
            wasTie: wasTie,
            wasGenreMatched: wasGenreMatched
        )
        context.insert(record)
    }

    // MARK: - Invariant maintenance

    /// Assign `0..<count` ranks in array order and refresh every score.
    private func renumberAndRescore(_ entries: [RankedEntry], sentiment: Sentiment) {
        let total = entries.count
        for (index, entry) in entries.enumerated() {
            if entry.rankInBucket != index {
                entry.rankInBucket = index
                entry.updatedAt = .now
            }
            let newScore = ScoreCalculator.score(rank: index, of: total, in: sentiment)
            if entry.score != newScore {
                entry.score = newScore
            }
        }
    }

    /// Rebuild ranks and scores for every bucket in a list. Cheap enough to run
    /// after an import or a migration.
    func rebuild(_ list: MediaList) {
        for sentiment in Sentiment.ranked {
            renumberAndRescore(bucket(list, sentiment), sentiment: sentiment)
        }
    }
}
