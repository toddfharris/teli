import Foundation

/// The user's answer to a single head-to-head comparison.
enum ComparisonOutcome: Sendable {
    /// The item being ranked is better than the one it was compared against.
    case newItemPreferred
    /// The already-ranked item is better.
    case existingPreferred
    /// Genuinely can't separate them — stop asking and place them adjacent.
    case tooClose
}

/// A binary search over one sentiment bucket, used to find where a new item belongs.
///
/// The bucket is an array ordered best-first. The session narrows a window
/// `[lo, hi)` of possible insertion indices; each comparison halves it. Placing an
/// item in a 500-entry bucket therefore takes ~9 questions rather than 500.
///
/// This type is deliberately pure: it knows only about *indices*, never about
/// SwiftData, items, or genres. That makes it exhaustively testable, and it lets
/// the caller decide which concrete entry a given index maps to (see
/// `pivotIndex(preferring:)`, which is how genre-aware comparison is layered on).
struct RankingSession: Sendable {

    /// Hard ceiling on questions asked. A perfect binary search over n items needs
    /// ceil(log2(n+1)) comparisons, so this cap only starts truncating past 255
    /// entries in a single bucket — at which point one extra question of precision
    /// is not worth the tedium.
    static let comparisonCeiling = 8

    /// Extra questions we're willing to ask in exchange for keeping comparisons
    /// within the same genre. See `pivotIndex(preferring:)`.
    static let defaultGenreAllowance = 2

    /// Number of entries already in the bucket.
    let bucketCount: Int

    /// Maximum comparisons this session will ask for.
    let maxComparisons: Int

    private(set) var lo: Int
    private(set) var hi: Int
    private(set) var comparisonsMade: Int = 0

    /// Set once the user says two items are too close to separate.
    private(set) var endedEarly: Bool = false

    /// - Parameters:
    ///   - bucketCount: how many entries are already in the target bucket.
    ///   - comparisonCeiling: hard cap on questions asked.
    ///   - extraComparisonAllowance: additional questions permitted so that
    ///     genre-matched pivots can be used more often. Placement stays exact
    ///     either way; a larger allowance just means more of the questions get to
    ///     be apples-to-apples.
    init(
        bucketCount: Int,
        comparisonCeiling: Int = RankingSession.comparisonCeiling,
        extraComparisonAllowance: Int = 0
    ) {
        let count = max(bucketCount, 0)
        self.bucketCount = count
        self.lo = 0
        self.hi = count
        let ideal = RankingSession.comparisonsNeeded(forWindowSize: count)
        let capped = max(0, min(comparisonCeiling, ideal))
        // The allowance only applies when there is actually a search to run.
        self.maxComparisons = capped == 0 ? 0 : capped + max(0, extraComparisonAllowance)
    }

    /// Comparisons a plain midpoint binary search needs to resolve a window of
    /// `size` candidate positions exactly.
    static func comparisonsNeeded(forWindowSize size: Int) -> Int {
        guard size > 0 else { return 0 }
        return Int(ceil(log2(Double(size + 1))))
    }

    /// True when no further comparison is useful.
    var isFinished: Bool {
        endedEarly || lo >= hi || comparisonsMade >= maxComparisons
    }

    /// Questions left to ask, for progress display. This is an estimate: it can
    /// tick down faster than expected when an answer closes the window early.
    var comparisonsRemaining: Int {
        guard !isFinished else { return 0 }
        let neededForWindow = RankingSession.comparisonsNeeded(forWindowSize: hi - lo)
        return min(budgetRemaining, max(neededForWindow, 1))
    }

    /// Questions we may still ask before hitting the cap.
    private var budgetRemaining: Int { maxComparisons - comparisonsMade }

    /// The zero-based rank the new item should be inserted at.
    ///
    /// Once the window has closed this is exact. If we stopped early (hit the cap),
    /// the midpoint of the remaining window is the best available estimate.
    var insertionIndex: Int {
        guard hi > lo else { return lo }
        return (lo + hi) / 2
    }

    /// Which already-ranked entry to compare against next, or nil if finished.
    ///
    /// `preferred` is an optional set of indices the caller would rather use — in
    /// practice, entries sharing a genre with the item being ranked. Comparing
    /// like against like ("which sitcom is better?") gives far more reliable
    /// answers than cross-genre questions, and this is Beli's own weak spot: it
    /// keeps asking you to compare a bakery to a steakhouse.
    ///
    /// The catch is that an off-centre pivot splits the window unevenly, so it
    /// costs more questions than a true midpoint would. We therefore only snap to
    /// a preferred index when the remaining question budget can still guarantee
    /// exact placement in the worst case — otherwise we fall back to the midpoint.
    /// Placement is never sacrificed for genre matching; at worst you get a
    /// cross-genre question. The `extraComparisonAllowance` passed at init buys
    /// slack for this, so a couple of extra questions makes most of them
    /// same-genre.
    func pivotIndex(preferring preferred: Set<Int> = []) -> Int? {
        guard !isFinished else { return nil }
        let midpoint = (lo + hi) / 2
        guard !preferred.isEmpty else { return midpoint }
        if preferred.contains(midpoint) { return midpoint }

        // Walk outward from the midpoint for the closest affordable preferred index.
        var offset = 1
        let maxOffset = max(midpoint - lo, hi - 1 - midpoint)
        while offset <= maxOffset {
            let below = midpoint - offset
            if below >= lo, preferred.contains(below), canAfford(pivot: below) { return below }
            let above = midpoint + offset
            if above < hi, preferred.contains(above), canAfford(pivot: above) { return above }
            offset += 1
        }
        return midpoint
    }

    /// Whether using `pivot` still leaves enough questions to finish exactly.
    ///
    /// Answering against `pivot` leaves either `[lo, pivot)` or `[pivot+1, hi)`,
    /// so the worst case is the larger of the two.
    private func canAfford(pivot: Int) -> Bool {
        let worstCaseWindow = max(pivot - lo, hi - (pivot + 1))
        return RankingSession.comparisonsNeeded(forWindowSize: worstCaseWindow) <= budgetRemaining - 1
    }

    /// Record the user's answer to the comparison against `pivot`.
    mutating func record(_ outcome: ComparisonOutcome, at pivot: Int) {
        guard !isFinished, pivot >= lo, pivot < hi else { return }
        comparisonsMade += 1

        switch outcome {
        case .newItemPreferred:
            // Better than the pivot, so it belongs somewhere above it.
            hi = pivot
        case .existingPreferred:
            // Worse than the pivot, so it belongs below it.
            lo = pivot + 1
        case .tooClose:
            // Settle immediately, just below the item it ties with.
            lo = pivot + 1
            hi = pivot + 1
            endedEarly = true
        }
    }
}
