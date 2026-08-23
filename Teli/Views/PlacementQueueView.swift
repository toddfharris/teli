import SwiftUI
import SwiftData

/// Works through the unplaced pile, running comparisons to slot each entry into
/// its bucket's order.
///
/// Resumable by design: each placement is committed as soon as it resolves, so
/// leaving halfway through keeps everything done so far. That matters because a
/// large import can't reasonably be ordered in one sitting.
struct PlacementQueueView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let list: MediaList

    @State private var entry: RankedEntry?
    @State private var session: RankingSession?
    @State private var bucketEntries: [RankedEntry] = []
    @State private var preferredIndices: Set<Int> = []
    @State private var pendingComparisons: [(winnerIsNew: Bool, opponent: RankedEntry, tie: Bool, genreMatched: Bool)] = []
    @State private var placedCount: Int = 0
    @State private var remainingCount: Int = 0

    private var store: RankingStore { RankingStore(context: context) }

    var body: some View {
        Group {
            if let entry, let session {
                if let pivot = session.pivotIndex(preferring: preferredIndices),
                   bucketEntries.indices.contains(pivot) {
                    comparison(entry: entry, session: session, pivot: pivot)
                } else {
                    // Nothing left to ask — commit and move on.
                    ProgressView()
                        .onAppear { commit(entry, at: session.insertionIndex) }
                }
            } else {
                summary
            }
        }
        .navigationTitle("Place your list")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if entry == nil { loadNext() } }
    }

    // MARK: - Comparison

    private func comparison(entry: RankedEntry, session: RankingSession, pivot: Int) -> some View {
        let opponent = bucketEntries[pivot]
        let isGenreMatched = preferredIndices.contains(pivot)

        return VStack(spacing: 18) {
            VStack(spacing: 4) {
                Text("\(remainingCount) left to place")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(entry.sentiment.displayName)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 8)

            VStack(spacing: 4) {
                Text("Which did you prefer?")
                    .font(.headline)
                Text("Question \(session.comparisonsMade + 1) of about \(max(session.comparisonsMade + session.comparisonsRemaining, session.comparisonsMade + 1))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if isGenreMatched {
                    Label("Same genre", systemImage: "square.stack.3d.up.fill")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                card(
                    title: entry.title,
                    subtitle: entry.item?.subtitle ?? "",
                    url: entry.item?.artworkURL,
                    kind: entry.item?.kind ?? .tvShow,
                    badge: "Placing"
                ) {
                    answer(.newItemPreferred, entry: entry, pivot: pivot, opponent: opponent, genreMatched: isGenreMatched)
                }
                card(
                    title: opponent.title,
                    subtitle: opponent.item?.subtitle ?? "",
                    url: opponent.item?.artworkURL,
                    kind: opponent.item?.kind ?? .tvShow,
                    badge: opponent.scoreText
                ) {
                    answer(.existingPreferred, entry: entry, pivot: pivot, opponent: opponent, genreMatched: isGenreMatched)
                }
            }
            .padding(.horizontal)

            Button {
                answer(.tooClose, entry: entry, pivot: pivot, opponent: opponent, genreMatched: isGenreMatched)
            } label: {
                Text("Too close to call")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal)

            Spacer()

            Button("Save and finish later") { dismiss() }
                .font(.subheadline)
                .padding(.bottom, 10)
        }
    }

    private func card(
        title: String,
        subtitle: String,
        url: URL?,
        kind: MediaKind,
        badge: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ArtworkView(url: url, kind: kind, width: 120)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var summary: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(.green)
            Text(placedCount == 0 ? "Nothing left to place" : "Placed \(placedCount)")
                .font(.title2.bold())
            Text("Your \(list.displayName.lowercased()) list is fully ordered.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .padding()
        }
    }

    // MARK: - Queue control

    private func loadNext() {
        let queue = store.allUnplaced(in: list)
        remainingCount = queue.count

        guard let next = queue.first else {
            entry = nil
            session = nil
            return
        }

        entry = next
        bucketEntries = store.bucket(list, next.sentiment)
        preferredIndices = next.item.map { store.genrePreferredIndices(for: $0, in: bucketEntries) } ?? []
        let allowance = preferredIndices.isEmpty ? 0 : RankingSession.defaultGenreAllowance
        pendingComparisons = []

        let newSession = RankingSession(
            bucketCount: bucketEntries.count,
            extraComparisonAllowance: allowance
        )
        session = newSession

        // An empty bucket needs no questions at all.
        if newSession.isFinished {
            commit(next, at: newSession.insertionIndex)
        }
    }

    private func answer(
        _ outcome: ComparisonOutcome,
        entry: RankedEntry,
        pivot: Int,
        opponent: RankedEntry,
        genreMatched: Bool
    ) {
        switch outcome {
        case .newItemPreferred:
            pendingComparisons.append((true, opponent, false, genreMatched))
        case .existingPreferred:
            pendingComparisons.append((false, opponent, false, genreMatched))
        case .tooClose:
            pendingComparisons.append((false, opponent, true, genreMatched))
        }

        session?.record(outcome, at: pivot)

        if let session, session.isFinished {
            commit(entry, at: session.insertionIndex)
        }
    }

    private func commit(_ entry: RankedEntry, at index: Int) {
        store.place(entry, at: index)

        for pending in pendingComparisons {
            store.log(
                list: list,
                winner: pending.winnerIsNew ? entry : pending.opponent,
                winnerTitle: pending.winnerIsNew ? entry.title : pending.opponent.title,
                loser: pending.winnerIsNew ? pending.opponent : entry,
                loserTitle: pending.winnerIsNew ? pending.opponent.title : entry.title,
                wasTie: pending.tie,
                wasGenreMatched: pending.genreMatched
            )
        }

        placedCount += 1
        pendingComparisons = []
        loadNext()
    }
}
