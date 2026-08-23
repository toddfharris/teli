import Foundation
import SwiftData

/// Something you want to get to but haven't yet — Beli's "want to try" list.
@Model
final class WatchlistItem {
    @Attribute(.unique) var id: UUID

    var item: MediaItem?

    /// `MediaList.rawValue`.
    var listRaw: String

    /// Higher sorts first. 0 = normal, 1 = starred.
    var priority: Int

    var note: String

    /// Who or what put this on your radar. Useful later for weighting
    /// recommendations by whose taste actually pans out.
    var source: String

    var createdAt: Date

    init(
        id: UUID = UUID(),
        item: MediaItem,
        list: MediaList,
        priority: Int = 0,
        note: String = "",
        source: String = "",
        createdAt: Date = .now
    ) {
        self.id = id
        self.item = item
        self.listRaw = list.rawValue
        self.priority = priority
        self.note = note
        self.source = source
        self.createdAt = createdAt
    }

    var list: MediaList {
        get { MediaList(rawValue: listRaw) ?? .tv }
        set { listRaw = newValue.rawValue }
    }

    var isStarred: Bool { priority > 0 }
}
