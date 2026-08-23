import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Bulk import: paste a list, match it against the catalogue, review, commit.
struct ImportView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let list: MediaList

    @State private var model = BulkImportModel()
    @State private var showingFileImporter = false
    @State private var itemsToBucket: [MediaItem] = []
    @State private var showingBucketPass = false

    private var store: RankingStore { RankingStore(context: context) }

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .input: inputStage
                case .resolving: resolvingStage
                case .review: reviewStage
                case .failed(let message): failureStage(message)
                }
            }
            .navigationTitle("Import \(list.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.commaSeparatedText, .plainText, .text],
                allowsMultipleSelection: false
            ) { result in
                loadFile(result)
            }
            .navigationDestination(isPresented: $showingBucketPass) {
                BucketPassView(items: itemsToBucket, list: list) {
                    dismiss()
                }
            }
        }
    }

    // MARK: - Input

    private var inputStage: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Paste your list")
                    .font(.headline)
                Text("One title per line. Numbered lists, bullets, “Title (2002)”, and Letterboxd or IMDb CSV exports all work.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 10)

            TextEditor(text: $model.rawText)
                .font(.body.monospaced())
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal)
                .overlay(alignment: .topLeading) {
                    if model.rawText.isEmpty {
                        Text("The Wire\nSeverance\nBreaking Bad")
                            .font(.body.monospaced())
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 18)
                            .allowsHitTesting(false)
                    }
                }

            HStack {
                Button {
                    showingFileImporter = true
                } label: {
                    Label("Choose a file", systemImage: "doc")
                        .font(.subheadline)
                }
                Spacer()
                let count = model.parsedPreviewCount
                Text(count == 1 ? "1 title found" : "\(count) titles found")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(count == 0 ? .tertiary : .secondary)
            }
            .padding(.horizontal)
            .padding(.top, 12)

            Button {
                model.resolve(in: list) { externalID in
                    store.existingEntry(forExternalID: externalID, in: list) != nil
                }
            } label: {
                Text("Look them up")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.parsedPreviewCount == 0)
            .padding()
        }
    }

    private func loadFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        // A security-scoped resource: access has to be opened and closed explicitly.
        let needsScope = url.startAccessingSecurityScopedResource()
        defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            model.rawText = text
        } else if let data = try? Data(contentsOf: url) {
            model.rawText = String(decoding: data, as: UTF8.self)
        }
    }

    // MARK: - Resolving

    private var resolvingStage: some View {
        VStack(spacing: 18) {
            Spacer()
            ProgressView(value: model.progressFraction)
                .progressViewStyle(.linear)
                .padding(.horizontal, 40)
            Text("Matching \(model.resolvedCount) of \(model.totalCount)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            if list == .music {
                Text("MusicBrainz asks for one lookup per second, so this takes a moment.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
            Spacer()
            Button("Stop") { model.cancelResolving() }
                .buttonStyle(.bordered)
                .padding(.bottom)
        }
    }

    // MARK: - Review

    private var reviewStage: some View {
        VStack(spacing: 0) {
            List {
                Section {
                    HStack {
                        summaryTile("\(model.importableCount)", "To import")
                        summaryTile("\(model.needsReviewCount)", "Need a look")
                        summaryTile("\(model.duplicateCount)", "Already ranked")
                    }
                } footer: {
                    if model.needsReviewCount > 0 {
                        Text("Tap anything marked “Check this” to pick the right match or leave it out.")
                    }
                }

                Section {
                    ForEach(model.candidates) { candidate in
                        CandidateRow(candidate: candidate)
                    }
                }
            }
            .listStyle(.insetGrouped)

            Button {
                commit()
            } label: {
                Text(model.importableCount == 0
                     ? "Nothing selected"
                     : "Import \(model.importableCount) and start bucketing")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.importableCount == 0)
            .padding()
        }
    }

    private func summaryTile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func failureStage(_ message: String) -> some View {
        VStack {
            Spacer()
            EmptyStateView(symbol: "exclamationmark.triangle", title: "Import stopped", message: message)
            Button("Back") { model.phase = .input }
                .buttonStyle(.bordered)
                .padding(.top)
            Spacer()
        }
    }

    // MARK: - Commit

    /// Turn the selected matches into persisted items, reusing any we already hold
    /// so a watchlisted show doesn't become a duplicate.
    private func commit() {
        var items: [MediaItem] = []
        for candidate in model.candidates where candidate.willImport {
            guard let result = candidate.selectedResult else { continue }
            if let existing = store.existingItem(forExternalID: result.id) {
                items.append(existing)
            } else {
                let item = result.makeItem()
                context.insert(item)
                items.append(item)
            }
        }
        guard !items.isEmpty else { return }
        itemsToBucket = items
        showingBucketPass = true
    }
}

// MARK: - Candidate row

private struct CandidateRow: View {
    @Bindable var candidate: ImportCandidate
    @State private var showingOptions = false

    var body: some View {
        Button {
            showingOptions = true
        } label: {
            HStack(spacing: 12) {
                if let result = candidate.selectedResult {
                    ArtworkView(
                        url: result.artworkURLString.flatMap(URL.init(string:)),
                        kind: result.kind,
                        width: 40
                    )
                } else {
                    ArtworkView(url: nil, kind: .tvShow, width: 40)
                        .opacity(0.5)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.selectedResult?.title ?? candidate.imported.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(candidate.willImport ? .primary : .secondary)

                    // Show what we read when it differs from what we matched.
                    if let result = candidate.selectedResult,
                       result.title != candidate.imported.title {
                        Text("from “\(candidate.imported.title)”")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    } else if let subtitle = candidate.selectedResult?.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)
                badge
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingOptions) {
            CandidateOptionsView(candidate: candidate)
        }
    }

    @ViewBuilder
    private var badge: some View {
        if candidate.alreadyRanked {
            Text("Ranked")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        } else if candidate.selection == nil {
            Text("Skipped")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        } else if candidate.confidence == .exact {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            Text(candidate.confidence.label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(candidate.confidence.needsReview ? .orange : .secondary)
        }
    }
}

/// Pick which catalogue hit a line refers to, or leave it out.
private struct CandidateOptionsView: View {
    @Bindable var candidate: ImportCandidate
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("You wrote", value: candidate.imported.sourceLine)
                    if candidate.alreadyRanked {
                        Text("This is already in your rankings, so it won't be imported again.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if candidate.options.isEmpty {
                    Section {
                        Text("No catalogue matches. You can add it by hand later from the Add tab.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("Matches") {
                        ForEach(Array(candidate.options.enumerated()), id: \.element.id) { index, option in
                            Button {
                                candidate.selection = index
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkView(
                                        url: option.artworkURLString.flatMap(URL.init(string:)),
                                        kind: option.kind,
                                        width: 40
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.title).font(.subheadline.weight(.medium))
                                        if !option.subtitle.isEmpty {
                                            Text(option.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if candidate.selection == index {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(candidate.alreadyRanked)
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        candidate.selection = nil
                        dismiss()
                    } label: {
                        Label("Leave this one out", systemImage: "minus.circle")
                    }
                }
            }
            .navigationTitle(candidate.imported.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
