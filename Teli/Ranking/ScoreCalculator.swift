import Foundation

/// Turns a rank position into a displayed 0–10 score.
///
/// Scores are always *derived*, never entered by hand. That is the whole point of
/// the comparison system: you say "this one was better", and the number falls out
/// of where the item landed. Two consequences worth knowing:
///
/// 1. Adding an item can shift the scores of its neighbours. That is correct —
///    the score means "how does this rank against everything else I've seen".
/// 2. A short list does not get to use the full width of its band. With three
///    ranked shows, claiming a perfect 10.0 and a bare 6.8 is not information you
///    actually have yet, so scores start clustered near the middle of the band and
///    fan out toward the edges as the list grows. See `confidence`.
enum ScoreCalculator {

    /// Number of entries in a bucket at which the band is used at full width.
    static let fullConfidenceCount = 10

    /// How much of the band's width a bucket of this size has earned, 0...1.
    static func confidence(forBucketSize count: Int) -> Double {
        guard count > 1 else { return 0 }
        return min(1.0, Double(count) / Double(fullConfidenceCount))
    }

    /// Score for the entry at `rank` (0 = best in its bucket) out of `count`.
    ///
    /// - Parameters:
    ///   - rank: zero-based position within the bucket, best first.
    ///   - count: total entries in the bucket.
    ///   - sentiment: the bucket, which supplies the score band.
    static func score(rank: Int, of count: Int, in sentiment: Sentiment) -> Double {
        let band = sentiment.band
        guard count > 0 else { return band.midpoint }
        guard count > 1 else { return round1(band.midpoint) }

        let clampedRank = min(max(rank, 0), count - 1)

        // 1.0 for the best entry in the bucket, 0.0 for the worst.
        let position = 1.0 - (Double(clampedRank) / Double(count - 1))

        // Pull toward the band midpoint until the bucket is big enough to justify
        // the extremes.
        let c = confidence(forBucketSize: count)
        let spread = 0.5 + (position - 0.5) * c

        return round1(band.lower + spread * band.span)
    }

    /// Scores for a whole bucket, index-aligned with the ranked entries.
    static func scores(forBucketSize count: Int, in sentiment: Sentiment) -> [Double] {
        (0..<max(count, 0)).map { score(rank: $0, of: count, in: sentiment) }
    }

    private static func round1(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}
