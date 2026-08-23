import SwiftUI
import SwiftData

/// One tap per item: loved it, fine, didn't like it, or skip.
///
/// This is the cheap half of ranking. Bucketing 200 shows is 200 taps; ordering
/// them is well over a thousand comparisons. Doing the cheap half first means a
/// big import produces something useful immediately, and the comparisons can
/// happen later in whatever doses you feel like.
struct BucketPassView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let items: [MediaItem]
    let list: MediaList

    /// Called when the pass finishes, so the importer can close itself.
    var onFinish: (() -> Void)?

    @State private var index: Int = 0
    @State private var bucketed: Int = 0
    @State private var skipped: Int = 0

    /// Enough history to undo, since a mis-tap during a fast pass is easy.
    @State private var history: [(entry: RankedEntry?, wasSkipped: Bool)] = []

    private var store: RankingStore { RankingStore(context: context) }

    private var current: MediaItem? {
        items.indices.contains(index) ? items[index] : nil
    }

    var body: some View {
        Group {
            if let item = current {
                pass(for: item)
            } else {
                summary
            }
        }
        .navigationTitle("Quick pass")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(current != nil)
        .toolbar {
            if current != nil, !history.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo() }
                }
            }
        }
    }

    // MARK: - The pass

    private func pass(for item: MediaItem) -> some View {
        VStack(spacing: 20) {
            VStack(spacing: 4) {
                Text("\(index + 1) of \(items.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                ProgressView(value: Double(index), total: Double(items.count))
                    .progressViewStyle(.linear)
            }
            .padding(.horizontal)
            .padding(.top, 8)

            Spacer(minLength: 0)

            VStack(spacing: 12) {
                ArtworkView(url: item.artworkURL, kind: item.kind, width: 150)
                Text(item.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)

            Spacer(minLength: 0)

            VStack(spacing: 10) {
                ForEach(Sentiment.ranked) { sentiment in
                    Button {
                        assign(sentiment, to: item)
                    } label: {
                        HStack {
                            Image(systemName: sentiment.symbolName)
                            Text(sentiment.displayName)
                                .font(.body.weight(.semibold))
                            Spacer()
                        }
                        .padding(.vertical, 15)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Button("Haven't seen it — skip") { skip() }
                    .font(.subheadline)
                    .padding(.top, 2)
            }
            .padding(.horizontal)
            .padding(.bottom, 12)
        }
    }

    private var summary: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(.green)
            Text("Bucketed \(bucketed)")
                .font(.title2.bold())
            if skipped > 0 {
                Text("\(skipped) skipped")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("They're in your list now, showing a mid-range score until you place them. Order them whenever you like from the Rankings tab.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            Button {
                onFinish?()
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

    // MARK: - Actions

    private func assign(_ sentiment: Sentiment, to item: MediaItem) {
        let entry = store.insertUnplaced(item: item, list: list, sentiment: sentiment)
        history.append((entry, false))
        bucketed += 1
        advance()
    }

    private func skip() {
        history.append((nil, true))
        skipped += 1
        advance()
    }

    private func advance() {
        withAnimation(.easeInOut(duration: 0.15)) {
            index += 1
        }
    }

    private func undo() {
        guard let last = history.popLast() else { return }
        if let entry = last.entry {
            store.delete(entry)
            bucketed -= 1
        } else if last.wasSkipped {
            skipped -= 1
        }
        withAnimation(.easeInOut(duration: 0.15)) {
            index = max(0, index - 1)
        }
    }
}
