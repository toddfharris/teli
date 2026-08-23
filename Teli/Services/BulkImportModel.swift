import Foundation
import Observation

/// One imported title paired with its candidate catalogue matches.
@Observable
final class ImportCandidate: Identifiable {
    let id: UUID
    let imported: ImportedTitle

    /// Catalogue hits, best match first.
    var options: [SearchResult]

    /// Index into `options`, or nil to skip this title on import.
    var selection: Int?

    var confidence: MatchConfidence

    /// True when this title is already ranked in the target list.
    var alreadyRanked: Bool = false

    init(imported: ImportedTitle, options: [SearchResult], confidence: MatchConfidence) {
        self.id = imported.id
        self.imported = imported
        self.options = options
        self.confidence = confidence
        // Pre-select confident matches; make the user look at the rest.
        self.selection = (confidence.needsReview || options.isEmpty) ? nil : 0
    }

    var selectedResult: SearchResult? {
        guard let selection, options.indices.contains(selection) else { return nil }
        return options[selection]
    }

    var willImport: Bool { selectedResult != nil && !alreadyRanked }
}

/// Drives the bulk import: paste text, resolve titles, review, commit.
@Observable
@MainActor
final class BulkImportModel {

    enum Phase: Equatable {
        case input
        case resolving
        case review
        case failed(String)
    }

    var phase: Phase = .input
    var rawText: String = ""
    var candidates: [ImportCandidate] = []

    /// Titles resolved so far, for the progress bar.
    var resolvedCount: Int = 0
    var totalCount: Int = 0

    private var resolveTask: Task<Void, Never>?
    private let musicBrainz = MusicBrainzClient()

    // MARK: - Derived state

    var parsedPreviewCount: Int {
        ImportParser.parse(rawText).count
    }

    var importableCount: Int {
        candidates.filter(\.willImport).count
    }

    var needsReviewCount: Int {
        candidates.filter { $0.confidence.needsReview && !$0.alreadyRanked }.count
    }

    var duplicateCount: Int {
        candidates.filter(\.alreadyRanked).count
    }

    var progressFraction: Double {
        totalCount == 0 ? 0 : Double(resolvedCount) / Double(totalCount)
    }

    // MARK: - Resolution

    /// Look every parsed title up in the catalogue.
    ///
    /// Sequential, with a per-source delay. MusicBrainz asks for no more than one
    /// request a second and will start returning 503s otherwise; TMDB is far more
    /// generous but there's no reason to hammer it either.
    func resolve(in list: MediaList, isAlreadyRanked: @escaping (String) -> Bool) {
        resolveTask?.cancel()

        let titles = ImportParser.parse(rawText)
        guard !titles.isEmpty else {
            phase = .failed("Couldn't find any titles in that. One per line works best.")
            return
        }

        candidates = []
        resolvedCount = 0
        totalCount = titles.count
        phase = .resolving

        let delay: Duration = list == .music ? .milliseconds(1100) : .milliseconds(120)

        resolveTask = Task { [weak self] in
            guard let self else { return }

            for (index, title) in titles.enumerated() {
                if Task.isCancelled { return }

                let results: [SearchResult]
                do {
                    results = try await self.search(title, in: list)
                } catch let error as SearchError {
                    // A missing key is fatal for the whole run; anything else just
                    // means this one title didn't resolve.
                    if case .missingTMDBKey = error {
                        self.phase = .failed(error.errorDescription ?? "Search unavailable.")
                        return
                    }
                    results = []
                } catch {
                    results = []
                }

                if Task.isCancelled { return }

                let ranked = TitleMatcher.rank(results, for: title)
                let candidate = ImportCandidate(
                    imported: title,
                    options: ranked.ordered,
                    confidence: ranked.best
                )
                if let best = ranked.ordered.first {
                    candidate.alreadyRanked = isAlreadyRanked(best.id)
                    if candidate.alreadyRanked { candidate.selection = nil }
                }

                self.candidates.append(candidate)
                self.resolvedCount = index + 1

                // No need to wait after the final lookup.
                if index < titles.count - 1 {
                    try? await Task.sleep(for: delay)
                }
            }

            if !Task.isCancelled {
                self.phase = .review
            }
        }
    }

    func cancelResolving() {
        resolveTask?.cancel()
        resolveTask = nil
        phase = .input
    }

    func reset() {
        resolveTask?.cancel()
        resolveTask = nil
        rawText = ""
        candidates = []
        resolvedCount = 0
        totalCount = 0
        phase = .input
    }

    private func search(_ title: ImportedTitle, in list: MediaList) async throws -> [SearchResult] {
        switch list {
        case .music:
            return try await musicBrainz.searchAlbums(title.title)
        case .tv, .movies:
            guard let key = SecretStore.read(.tmdbAPIKey) else {
                throw SearchError.missingTMDBKey
            }
            return try await TMDBClient(apiKey: key).search(title.title, kind: list.primaryKind)
        }
    }

    // MARK: - Bulk selection helpers

    func selectAllConfident() {
        for candidate in candidates where !candidate.alreadyRanked {
            if !candidate.confidence.needsReview, !candidate.options.isEmpty {
                candidate.selection = 0
            }
        }
    }

    func skipAllNeedingReview() {
        for candidate in candidates where candidate.confidence.needsReview {
            candidate.selection = nil
        }
    }
}
