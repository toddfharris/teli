import Foundation
import SwiftData

/// A canonical piece of media — a show, a movie, an album. Deliberately separate
/// from your opinion of it (`RankedEntry`), because the same item can appear in
/// both your watchlist and your rankings, and because seasons need to hang off
/// their parent show.
@Model
final class MediaItem {
    /// Stable identity independent of any external catalogue.
    @Attribute(.unique) var id: UUID

    /// `MediaKind.rawValue`. Stored as a string so that adding kinds later can't
    /// invalidate an existing store.
    var kindRaw: String

    var title: String
    var year: Int?
    var overview: String
    var genres: [String]

    /// Directors, creators, or the recording artist depending on kind.
    var credit: String

    /// Poster/cover art URL, resolved at save time.
    var artworkURLString: String?

    /// Namespaced external identity, e.g. `tmdb:tv:1396` or `mbid:release-group:...`.
    /// Used to avoid adding the same show twice.
    var externalID: String?

    /// Set when this item is a season, pointing at its show. This is the seam that
    /// lets season-level ranking arrive later without a migration.
    var parentItemID: UUID?
    var seasonNumber: Int?

    var addedAt: Date

    init(
        id: UUID = UUID(),
        kind: MediaKind,
        title: String,
        year: Int? = nil,
        overview: String = "",
        genres: [String] = [],
        credit: String = "",
        artworkURLString: String? = nil,
        externalID: String? = nil,
        parentItemID: UUID? = nil,
        seasonNumber: Int? = nil,
        addedAt: Date = .now
    ) {
        self.id = id
        self.kindRaw = kind.rawValue
        self.title = title
        self.year = year
        self.overview = overview
        self.genres = genres
        self.credit = credit
        self.artworkURLString = artworkURLString
        self.externalID = externalID
        self.parentItemID = parentItemID
        self.seasonNumber = seasonNumber
        self.addedAt = addedAt
    }

    var kind: MediaKind {
        get { MediaKind(rawValue: kindRaw) ?? .tvShow }
        set { kindRaw = newValue.rawValue }
    }

    var artworkURL: URL? {
        artworkURLString.flatMap(URL.init(string:))
    }

    /// "1999" or "" — used under the title in list rows.
    var yearText: String {
        year.map(String.init) ?? ""
    }

    /// "Drama · 1999" style subtitle.
    var subtitle: String {
        [credit.isEmpty ? nil : credit, yearText.isEmpty ? nil : yearText]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}
