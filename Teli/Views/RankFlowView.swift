import SwiftUI
import SwiftData

/// The add-and-rank flow: pick a bucket, answer comparisons, see where it landed.
struct RankFlowView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    /// The item being ranked. Already persisted by the time we get here.
    let item: MediaItem
    let list: MediaList

    /// Called with the finished entry so the caller can navigate to it.
    var onFinish: ((RankedEntry) -> Void)?

    private enum Stage {
        case sentiment
        case comparing
        case done
    }

    @State private var stage: Stage = .sentiment
    @State private var sentiment: Sentiment?
    @State private var session: RankingSession?
    @State private var bucketEntries: [RankedEntry] = []
    @State private var preferredIndices: Set<Int> = []
    @State private var pendingComparisons: [(winner: RankedEntry?, winnerTitle: String, loser: RankedEntry?, loserTitle: String, tie: Bool, genreMatched: Bool)] = []
    @State private var placedEntry: RankedEntry?
    @State private var notes: String = ""

    private var store: RankingStore { RankingStore(context: context) }

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .sentiment: sentimentStage
                case .comparing: comparisonStage
                case .done: doneStage
                }
            }
            .navigationTitle(stage == .done ? "Ranked" : "Rank It")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if stage != .done {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }

    // MARK: - Stage 1: the coarse judgement

    private var sentimentStage: some View {
        VStack(spacing: 24) {
            VStack(spacing: 12) {
                ArtworkView(url: item.artworkURL, kind: item.kind, width: 110)
                Text(item.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 12)

            Text("How was it?")
                .font(.headline)

            VStack(spacing: 10) {
                ForEach(Sentiment.ranked) { option in
                    Button {
                        begin(with: option)
                    } label: {
                        HStack {
                            Image(systemName: option.symbolName)
                            Text(option.displayName)
                                .font(.body.weight(.semibold))
                            Spacer()
                            Text("\(store.bucket(list, option).count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 14)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)

            Spacer()
        }
    }

    // MARK: - Stage 2: comparisons

    @ViewBuilder
    private var comparisonStage: some View {
        if let session, let sentiment, let pivot = session.pivotIndex(preferring: preferredIndices),
           bucketEntries.indices.contains(pivot) {
            let opponent = bucketEntries[pivot]
            let isGenreMatched = preferredIndices.contains(pivot)

            VStack(spacing: 20) {
                VStack(spacing: 6) {
                    Text("Which did you prefer?")
                        .font(.headline)
                    Text(progressText(for: session))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if isGenreMatched {
                        Label("Same genre", systemImage: "square.stack.3d.up.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.top, 8)

                HStack(alignment: .top, spacing: 12) {
                    comparisonCard(
                        title: item.title,
                        subtitle: item.subtitle,
                        artworkURL: item.artworkURL,
                        kind: item.kind,
                        badge: "New"
                    ) {
                        answer(.newItemPreferred, pivot: pivot, opponent: opponent, genreMatched: isGenreMatched)
                    }

                    comparisonCard(
                        title: opponent.title,
                        subtitle: opponent.item?.subtitle ?? "",
                        artworkURL: opponent.item?.artworkURL,
                        kind: opponent.item?.kind ?? .tvShow,
                        badge: opponent.scoreText
                    ) {
                        answer(.existingPreferred, pivot: pivot, opponent: opponent, genreMatched: isGenreMatched)
                    }
                }
                .padding(.horizontal)

                Button {
                    answer(.tooClose, pivot: pivot, opponent: opponent, genreMatched: isGenreMatched)
                } label: {
                    Text("Too close to call")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal)

                Spacer()
            }
            .animation(.easeInOut(duration: 0.15), value: session.comparisonsMade)
        } else {
            // No comparisons needed or possible — settle immediately.
            ProgressView()
                .onAppear { finish() }
        }
    }

    private func comparisonCard(
        title: String,
        subtitle: String,
        artworkURL: URL?,
        kind: MediaKind,
        badge: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ArtworkView(url: artworkURL, kind: kind, width: 120)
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

    private func progressText(for session: RankingSession) -> String {
        let asked = session.comparisonsMade + 1
        let total = session.comparisonsMade + session.comparisonsRemaining
        return "Question \(asked) of about \(max(total, asked))"
    }

    // MARK: - Stage 3: the result

    @ViewBuilder
    private var doneStage: some View {
        if let placedEntry {
            let ranked = store.allEntries(in: list)
            let globalRank = (ranked.firstIndex { $0.id == placedEntry.id } ?? 0) + 1

            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    ArtworkView(url: item.artworkURL, kind: item.kind, width: 110)
                    Text(item.title)
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                    ScoreBadge(score: placedEntry.score, sentiment: placedEntry.sentiment, prominent: true)
                    Text("#\(globalRank) of \(ranked.count) in \(list.displayName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 16)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Notes")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("Anything worth remembering?", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.plain)
                        .padding(10)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(.horizontal)

                Spacer()

                Button {
                    placedEntry.notes = notes
                    placedEntry.updatedAt = .now
                    onFinish?(placedEntry)
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
        } else {
            ProgressView()
        }
    }

    // MARK: - Flow control

    private func begin(with option: Sentiment) {
        sentiment = option
        bucketEntries = store.bucket(list, option)
        preferredIndices = store.genrePreferredIndices(for: item, in: bucketEntries)

        // Only spend the extra questions on genre matching when there's genre
        // matching to be had.
        let allowance = preferredIndices.isEmpty ? 0 : RankingSession.defaultGenreAllowance
        session = RankingSession(bucketCount: bucketEntries.count, extraComparisonAllowance: allowance)

        if session?.isFinished == true {
            finish()
        } else {
            stage = .comparing
        }
    }

    private func answer(
        _ outcome: ComparisonOutcome,
        pivot: Int,
        opponent: RankedEntry,
        genreMatched: Bool
    ) {
        // The comparison log is written only once the placement is committed, so a
        // cancelled flow leaves no trace.
        switch outcome {
        case .newItemPreferred:
            pendingComparisons.append((nil, item.title, opponent, opponent.title, false, genreMatched))
        case .existingPreferred:
            pendingComparisons.append((opponent, opponent.title, nil, item.title, false, genreMatched))
        case .tooClose:
            pendingComparisons.append((opponent, opponent.title, nil, item.title, true, genreMatched))
        }

        session?.record(outcome, at: pivot)

        if session?.isFinished == true {
            finish()
        }
    }

    private func finish() {
        guard let sentiment, let session, placedEntry == nil else { return }

        let entry = store.insert(
            item: item,
            list: list,
            sentiment: sentiment,
            at: session.insertionIndex
        )

        // Now that the new entry exists, the log can reference it on both sides.
        for pending in pendingComparisons {
            store.log(
                list: list,
                winner: pending.winner ?? entry,
                winnerTitle: pending.winnerTitle,
                loser: pending.loser ?? entry,
                loserTitle: pending.loserTitle,
                wasTie: pending.tie,
                wasGenreMatched: pending.genreMatched
            )
        }

        placedEntry = entry
        stage = .done
    }
}
