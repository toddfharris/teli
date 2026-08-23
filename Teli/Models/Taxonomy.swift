import Foundation

// MARK: - Media kinds

/// The concrete type of a piece of media. `tvSeason` exists so that season-level
/// ranking can be added later without a schema migration: a season is simply an
/// item whose `parentItemID` points at its show.
enum MediaKind: String, Codable, CaseIterable, Sendable {
    case tvShow
    case tvSeason
    case movie
    case album

    var displayName: String {
        switch self {
        case .tvShow: return "TV Show"
        case .tvSeason: return "Season"
        case .movie: return "Movie"
        case .album: return "Album"
        }
    }
}

/// A ranking universe. Each list is ordered completely independently — your #1
/// movie and your #1 album never get compared to each other.
enum MediaList: String, Codable, CaseIterable, Identifiable, Sendable {
    case tv
    case movies
    case music

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tv: return "TV"
        case .movies: return "Movies"
        case .music: return "Music"
        }
    }

    var symbolName: String {
        switch self {
        case .tv: return "tv"
        case .movies: return "film"
        case .music: return "record.circle"
        }
    }

    /// The kinds of item that belong in this list.
    var kinds: [MediaKind] {
        switch self {
        case .tv: return [.tvShow, .tvSeason]
        case .movies: return [.movie]
        case .music: return [.album]
        }
    }

    var primaryKind: MediaKind {
        switch self {
        case .tv: return .tvShow
        case .movies: return .movie
        case .music: return .album
        }
    }

    /// The verb used in ranking prompts, e.g. "Which did you enjoy more?"
    var consumptionVerb: String {
        switch self {
        case .tv, .movies: return "watched"
        case .music: return "listened to"
        }
    }
}

// MARK: - Sentiment buckets

/// A score range that a sentiment bucket maps onto.
struct ScoreBand: Sendable {
    let lower: Double
    let upper: Double

    var midpoint: Double { (lower + upper) / 2 }
    var span: Double { upper - lower }
}

/// The coarse first-pass judgement. This partitions each list into three
/// contiguous zones; the binary search then only ever runs *inside* one zone,
/// which is what keeps comparisons meaningful.
enum Sentiment: String, Codable, CaseIterable, Identifiable, Sendable {
    case liked
    case fine
    case disliked

    var id: String { rawValue }

    /// Sort order across buckets — liked entries always outrank fine ones, etc.
    var globalOrder: Int {
        switch self {
        case .liked: return 0
        case .fine: return 1
        case .disliked: return 2
        }
    }

    var band: ScoreBand {
        switch self {
        case .liked: return ScoreBand(lower: 6.8, upper: 10.0)
        case .fine: return ScoreBand(lower: 3.4, upper: 6.7)
        case .disliked: return ScoreBand(lower: 0.0, upper: 3.3)
        }
    }

    var displayName: String {
        switch self {
        case .liked: return "Loved it"
        case .fine: return "It was fine"
        case .disliked: return "Didn't like it"
        }
    }

    var shortName: String {
        switch self {
        case .liked: return "Loved"
        case .fine: return "Fine"
        case .disliked: return "Nope"
        }
    }

    var symbolName: String {
        switch self {
        case .liked: return "hand.thumbsup.fill"
        case .fine: return "hand.raised.fill"
        case .disliked: return "hand.thumbsdown.fill"
        }
    }

    /// Buckets in display order, best first.
    static var ranked: [Sentiment] { [.liked, .fine, .disliked] }
}
