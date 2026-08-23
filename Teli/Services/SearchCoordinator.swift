import Foundation
import Observation

/// Routes a query to the right catalogue and holds the search UI's state.
///
/// Debounced, and cancels the in-flight request when the query changes, so typing
/// "the sopranos" issues one search rather than eleven — which also keeps us
/// inside MusicBrainz's rate limit.
@Observable
@MainActor
final class SearchCoordinator {

    /// How long to wait after the last keystroke before searching.
    private static let debounce: Duration = .milliseconds(350)

    var query: String = ""
    var results: [SearchResult] = []
    var isSearching: Bool = false
    var errorMessage: String?

    /// True when TV/movie search is unavailable for want of a key.
    var needsTMDBKey: Bool = false

    private var searchTask: Task<Void, Never>?
    private let musicBrainz = MusicBrainzClient()

    /// Kick off a debounced search for the current query.
    func search(in list: MediaList) {
        searchTask?.cancel()

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            results = []
            isSearching = false
            errorMessage = nil
            return
        }

        isSearching = true
        errorMessage = nil

        searchTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }

            do {
                let found = try await self.performSearch(trimmed, in: list)
                guard !Task.isCancelled else { return }
                self.results = found
                self.errorMessage = found.isEmpty ? "No matches for “\(trimmed)”." : nil
                self.needsTMDBKey = false
            } catch let error as SearchError {
                guard !Task.isCancelled else { return }
                self.results = []
                self.errorMessage = error.errorDescription
                if case .missingTMDBKey = error { self.needsTMDBKey = true }
            } catch {
                guard !Task.isCancelled else { return }
                self.results = []
                self.errorMessage = error.localizedDescription
            }
            self.isSearching = false
        }
    }

    /// Clear everything, e.g. when the sheet is dismissed or the list changes.
    func reset() {
        searchTask?.cancel()
        query = ""
        results = []
        isSearching = false
        errorMessage = nil
    }

    private func performSearch(_ query: String, in list: MediaList) async throws -> [SearchResult] {
        switch list {
        case .music:
            return try await musicBrainz.searchAlbums(query)
        case .tv, .movies:
            guard let key = SecretStore.read(.tmdbAPIKey) else {
                throw SearchError.missingTMDBKey
            }
            let client = TMDBClient(apiKey: key)
            return try await client.search(query, kind: list.primaryKind)
        }
    }
}
