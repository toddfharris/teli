import Foundation
import SwiftData

/// A single head-to-head judgement, kept forever.
///
/// This is the most valuable table in the app and the reason the architecture is
/// worth more than the feature set. The ranked list is only a *summary* of your
/// opinions; the comparison log is the raw data. Keeping it means we can later:
///
/// - recompute the whole ordering with a proper pairwise model (Bradley–Terry or
///   Elo) to smooth out inconsistent answers, without ever re-asking anything;
/// - detect contradictions ("you've said A > B and B > A") and offer a tiebreak;
/// - run "refine my top 20" sessions that add signal to an existing order;
/// - rebuild a list from scratch after a bad import or an accidental delete.
///
/// Entries are referenced by ID rather than relationship on purpose: the log must
/// survive the deletion of either side.
@Model
final class ComparisonRecord {
    @Attribute(.unique) var id: UUID

    /// `MediaList.rawValue` the comparison happened in.
    var listRaw: String

    /// The item the user preferred. Nil only if the record predates an entry's
    /// deletion cleanup.
    var winnerEntryID: UUID?
    var loserEntryID: UUID?

    /// Titles captured at the time, so the log stays readable after deletions.
    var winnerTitle: String
    var loserTitle: String

    /// True when the user declined to separate them.
    var wasTie: Bool

    /// True when both sides shared a genre — lets us measure how often the
    /// genre-aware pivot is actually working.
    var wasGenreMatched: Bool

    var createdAt: Date

    init(
        id: UUID = UUID(),
        list: MediaList,
        winnerEntryID: UUID?,
        loserEntryID: UUID?,
        winnerTitle: String,
        loserTitle: String,
        wasTie: Bool = false,
        wasGenreMatched: Bool = false,
        createdAt: Date = .now
    ) {
        self.id = id
        self.listRaw = list.rawValue
        self.winnerEntryID = winnerEntryID
        self.loserEntryID = loserEntryID
        self.winnerTitle = winnerTitle
        self.loserTitle = loserTitle
        self.wasTie = wasTie
        self.wasGenreMatched = wasGenreMatched
        self.createdAt = createdAt
    }

    var list: MediaList {
        MediaList(rawValue: listRaw) ?? .tv
    }
}
