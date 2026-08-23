import Foundation

/// A catalogue hit, before the user commits to adding it.
///
/// Normalised across TMDB and MusicBrainz so the search UI never branches on
/// which backend produced a row.
struct SearchResult: Identifiable, Hashable, Sendable {
    /// Namespaced external identity, e.g. `tmdb:tv:1396`. Doubles as the row id.
    let id: String
    let kind: MediaKind
    let title: String
    let year: Int?
    let overview: String
    let genres: [String]
    let credit: String
    let artworkURLString: String?

    /// Popularity or relevance, used only for ordering results.
    let relevance: Double

    var subtitle: String {
        [credit.isEmpty ? nil : credit, year.map(String.init)]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// Build the persistent item this result stands for.
    func makeItem() -> MediaItem {
        MediaItem(
            kind: kind,
            title: title,
            year: year,
            overview: overview,
            genres: genres,
            credit: credit,
            artworkURLString: artworkURLString,
            externalID: id
        )
    }

    /// A hand-entered item, for things the catalogues don't have (or when no TMDB
    /// key is configured yet).
    static func manual(title: String, year: Int?, kind: MediaKind) -> SearchResult {
        SearchResult(
            id: "manual:\(kind.rawValue):\(UUID().uuidString)",
            kind: kind,
            title: title,
            year: year,
            overview: "",
            genres: [],
            credit: "",
            artworkURLString: nil,
            relevance: 0
        )
    }
}

/// Why a search couldn't run or returned nothing useful.
enum SearchError: LocalizedError {
    case missingTMDBKey
    case network(String)
    case decoding(String)
    case rateLimited

    var errorDescription: String? {
        switch self {
        case .missingTMDBKey:
            return "Add a TMDB API key in Settings to search TV and movies."
        case .network(let detail):
            return "Couldn't reach the catalogue: \(detail)"
        case .decoding(let detail):
            return "Unexpected response from the catalogue: \(detail)"
        case .rateLimited:
            return "Too many searches at once. Give it a second and try again."
        }
    }
}
