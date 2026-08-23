import Foundation
import SwiftData

/// Bridges a catalogue hit to its persistent form.
///
/// Kept apart from `SearchResult` itself so that type stays free of SwiftData and
/// can be exercised by the offline test suite alongside `TitleMatcher`.
extension SearchResult {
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
}
