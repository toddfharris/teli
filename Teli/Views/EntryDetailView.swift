import SwiftUI
import SwiftData

/// One ranked entry: its score, where it sits, notes, and the escape hatches for
/// fixing a placement you disagree with.
struct EntryDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @Bindable var entry: RankedEntry

    /// Called when the user wants to redo the comparisons. The entry is removed
    /// and its item handed back so the caller can start a fresh ranking flow.
    var onReRank: ((MediaItem) -> Void)?

    @State private var showingDeleteConfirmation = false
    @State private var tagInput: String = ""

    private var store: RankingStore { RankingStore(context: context) }

    private var globalPosition: Int? {
        let ordered = store.allEntries(in: entry.list)
        return ordered.firstIndex { $0.id == entry.id }.map { $0 + 1 }
    }

    private var neighbours: (above: RankedEntry?, below: RankedEntry?) {
        let ordered = store.allEntries(in: entry.list)
        guard let index = ordered.firstIndex(where: { $0.id == entry.id }) else { return (nil, nil) }
        return (
            index > 0 ? ordered[index - 1] : nil,
            index < ordered.count - 1 ? ordered[index + 1] : nil
        )
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    ArtworkView(url: entry.item?.artworkURL, kind: entry.item?.kind ?? .tvShow, width: 84)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.title)
                            .font(.title3.bold())
                        if let subtitle = entry.item?.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 8) {
                            ScoreBadge(score: entry.score, sentiment: entry.sentiment, prominent: true)
                            if let position = globalPosition {
                                Text("#\(position)")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Where it sits") {
                LabeledContent("Bucket", value: entry.sentiment.displayName)
                if let above = neighbours.above {
                    LabeledContent("Just better") {
                        Text(above.title).lineLimit(1)
                    }
                }
                if let below = neighbours.below {
                    LabeledContent("Just worse") {
                        Text(below.title).lineLimit(1)
                    }
                }
            }

            Section("Notes") {
                TextField("What did you think?", text: $entry.notes, axis: .vertical)
                    .lineLimit(3...10)
            }

            Section("Details") {
                DatePicker(
                    "Finished",
                    selection: Binding(
                        get: { entry.consumedOn ?? Date() },
                        set: { entry.consumedOn = $0 }
                    ),
                    displayedComponents: .date
                )
                Toggle("Was a revisit", isOn: $entry.isRevisit)
                if let genres = entry.item?.genres, !genres.isEmpty {
                    LabeledContent("Genres", value: genres.joined(separator: ", "))
                }
            }

            Section {
                Button {
                    guard let item = store.detachForReRank(entry) else { return }
                    dismiss()
                    onReRank?(item)
                } label: {
                    Label("Redo comparisons", systemImage: "arrow.triangle.2.circlepath")
                }

                Button(role: .destructive) {
                    showingDeleteConfirmation = true
                } label: {
                    Label("Remove from rankings", systemImage: "trash")
                }
            } footer: {
                Text("Redoing comparisons removes this entry and ranks it again from scratch. Your other rankings are untouched.")
            }
        }
        .navigationTitle(entry.item?.kind.displayName ?? "Entry")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: entry.notes) { _, _ in entry.updatedAt = .now }
        .confirmationDialog(
            "Remove “\(entry.title)”?",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                store.delete(entry)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everything below it moves up one place.")
        }
    }
}
