import Foundation

// A dependency-free test harness for Teli's ranking core.
//
// The ranking logic (RankingSession, ScoreCalculator) is deliberately pure
// Foundation, so it can be compiled and exercised without Xcode, a simulator, or
// a test host:
//
//     swift Tests/run_ranking_tests.swift
//
// or directly:
//
//     swiftc -o /tmp/telitests Teli/Models/Taxonomy.swift \
//         Teli/Ranking/ScoreCalculator.swift Teli/Ranking/RankingSession.swift \
//         Tests/RankingLogicTests.swift && /tmp/telitests

var failures: [String] = []
var checksRun = 0

func check(_ condition: Bool, _ message: String, line: Int = #line) {
    checksRun += 1
    if !condition { failures.append("line \(line): \(message)") }
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String, line: Int = #line) {
    checksRun += 1
    if actual != expected {
        failures.append("line \(line): \(message) — expected \(expected), got \(actual)")
    }
}

// MARK: - Reference model
//
// Drives a RankingSession against a known-good ordered bucket, answering each
// comparison the way a perfectly consistent user would, and returns where the
// item landed. `trueRank` is the index the item genuinely belongs at.

func simulatePlacement(
    trueRank: Int,
    bucket: [Int],
    preferred: Set<Int> = [],
    ceiling: Int = RankingSession.comparisonCeiling,
    allowance: Int = 0
) -> (index: Int, comparisons: Int, preferredPivots: Int) {
    // bucket holds "quality" values, ordered best-first (descending).
    // The new item's quality places it exactly at trueRank.
    var session = RankingSession(
        bucketCount: bucket.count,
        comparisonCeiling: ceiling,
        extraComparisonAllowance: allowance
    )
    var preferredPivots = 0
    while let pivot = session.pivotIndex(preferring: preferred) {
        if preferred.contains(pivot) { preferredPivots += 1 }
        // A consistent user prefers the new item iff it truly ranks above the pivot.
        let outcome: ComparisonOutcome = trueRank <= pivot ? .newItemPreferred : .existingPreferred
        session.record(outcome, at: pivot)
    }
    return (session.insertionIndex, session.comparisonsMade, preferredPivots)
}

// MARK: - RankingSession: empty and tiny buckets

do {
    let session = RankingSession(bucketCount: 0)
    check(session.isFinished, "empty bucket needs no comparisons")
    checkEqual(session.insertionIndex, 0, "first item in a bucket goes to rank 0")
    checkEqual(session.maxComparisons, 0, "empty bucket asks nothing")
}

do {
    var session = RankingSession(bucketCount: 1)
    check(!session.isFinished, "one existing entry requires one comparison")
    checkEqual(session.maxComparisons, 1, "single-entry bucket needs exactly 1 comparison")
    guard let pivot = session.pivotIndex() else {
        failures.append("expected a pivot for a 1-entry bucket"); exit(1)
    }
    checkEqual(pivot, 0, "pivot of a 1-entry bucket is index 0")
    session.record(.newItemPreferred, at: pivot)
    check(session.isFinished, "session finished after the only comparison")
    checkEqual(session.insertionIndex, 0, "winning against the only entry takes rank 0")
}

do {
    var session = RankingSession(bucketCount: 1)
    let pivot = session.pivotIndex()!
    session.record(.existingPreferred, at: pivot)
    checkEqual(session.insertionIndex, 1, "losing to the only entry takes rank 1")
}

// MARK: - RankingSession: exhaustive correctness

// For every bucket size up to 200, and every possible true rank, a consistent
// user must land the item at exactly the right index.
for size in 0...200 {
    let bucket = Array((0..<size).reversed()) // descending quality
    let ceiling = 64 // large enough that the cap never truncates
    for trueRank in 0...size {
        let result = simulatePlacement(trueRank: trueRank, bucket: bucket, ceiling: ceiling)
        checkEqual(
            result.index, trueRank,
            "bucket size \(size), true rank \(trueRank): binary search landed wrong"
        )
    }
}

// MARK: - RankingSession: comparison counts

do {
    // ceil(log2(n+1)) comparisons is the guarantee.
    let expectations: [(Int, Int)] = [(0, 0), (1, 1), (2, 2), (3, 2), (7, 3), (15, 4), (100, 7), (255, 8)]
    for (size, expected) in expectations {
        let session = RankingSession(bucketCount: size, comparisonCeiling: 64)
        checkEqual(session.maxComparisons, expected, "bucket of \(size) should need \(expected) comparisons")
    }
}

do {
    // Worst case never exceeds the advertised maximum.
    for size in [5, 20, 63, 150] {
        let bucket = Array((0..<size).reversed())
        let advertised = RankingSession(bucketCount: size, comparisonCeiling: 64).maxComparisons
        for trueRank in 0...size {
            let result = simulatePlacement(trueRank: trueRank, bucket: bucket, ceiling: 64)
            check(
                result.comparisons <= advertised,
                "bucket \(size) rank \(trueRank): used \(result.comparisons) > advertised \(advertised)"
            )
        }
    }
}

do {
    // The default ceiling of 8 is enough for exact placement up to 255 entries.
    let size = 255
    let bucket = Array((0..<size).reversed())
    for trueRank in [0, 1, 77, 128, 199, 254, 255] {
        let result = simulatePlacement(trueRank: trueRank, bucket: bucket)
        checkEqual(result.index, trueRank, "default ceiling should place rank \(trueRank) exactly in 255 entries")
    }
}

// MARK: - RankingSession: too-close-to-call

do {
    var session = RankingSession(bucketCount: 20)
    let pivot = session.pivotIndex()!
    session.record(.tooClose, at: pivot)
    check(session.isFinished, "tooClose ends the session immediately")
    checkEqual(session.insertionIndex, pivot + 1, "a tie places the new item just below its twin")
    checkEqual(session.comparisonsMade, 1, "tooClose still counts as a comparison")
}

do {
    // A tie deep in the search still resolves next to the tied item.
    var session = RankingSession(bucketCount: 50)
    let first = session.pivotIndex()!
    session.record(.existingPreferred, at: first)
    let second = session.pivotIndex()!
    session.record(.tooClose, at: second)
    checkEqual(session.insertionIndex, second + 1, "late tie places adjacent to the tied entry")
}

// MARK: - RankingSession: invalid input is ignored

do {
    var session = RankingSession(bucketCount: 10)
    session.record(.newItemPreferred, at: 99) // out of window
    checkEqual(session.comparisonsMade, 0, "out-of-window pivot is ignored")
    session.record(.newItemPreferred, at: -1)
    checkEqual(session.comparisonsMade, 0, "negative pivot is ignored")
    let negative = RankingSession(bucketCount: -5)
    checkEqual(negative.bucketCount, 0, "negative bucket size clamps to zero")
    check(negative.isFinished, "negative bucket size yields a finished session")
}

// MARK: - Genre-aware pivot selection

do {
    // With preferred indices available, the pivot should snap to the nearest one.
    let session = RankingSession(bucketCount: 100)
    // True midpoint is 50; nearest preferred is 47.
    let pivot = session.pivotIndex(preferring: [10, 47, 80])
    checkEqual(pivot, 47, "pivot snaps to nearest preferred index")
}

do {
    // Ties in distance resolve to the lower (better-ranked) index.
    let session = RankingSession(bucketCount: 100)
    let pivot = session.pivotIndex(preferring: [48, 52])
    checkEqual(pivot, 48, "equidistant preferred indices resolve upward")
}

do {
    // An exact-midpoint preferred index is used as-is.
    let session = RankingSession(bucketCount: 100)
    checkEqual(session.pivotIndex(preferring: [50]), 50, "midpoint preferred index used directly")
}

do {
    // Preferred indices outside the live window must be ignored.
    var session = RankingSession(bucketCount: 100)
    session.record(.newItemPreferred, at: 50) // window is now [0, 50)
    let pivot = session.pivotIndex(preferring: [75, 90])!
    check(pivot >= 0 && pivot < 50, "pivot must stay inside the window, got \(pivot)")
    checkEqual(pivot, 25, "with no in-window preference, fall back to the midpoint")
}

do {
    // Genre preference must never cost correctness, at any allowance.
    for allowance in [0, 1, 2, 4] {
        for size in [10, 33, 64, 128] {
            let bucket = Array((0..<size).reversed())
            // Every third entry shares the genre.
            let preferred = Set((0..<size).filter { $0 % 3 == 0 })
            let advertised = RankingSession(
                bucketCount: size, comparisonCeiling: 64, extraComparisonAllowance: allowance
            ).maxComparisons
            for trueRank in 0...size {
                let result = simulatePlacement(
                    trueRank: trueRank, bucket: bucket, preferred: preferred,
                    ceiling: 64, allowance: allowance
                )
                checkEqual(
                    result.index, trueRank,
                    "genre pivots (allowance \(allowance)), size \(size), rank \(trueRank): wrong placement"
                )
                check(
                    result.comparisons <= advertised,
                    "genre pivots must respect the budget: used \(result.comparisons) > \(advertised)"
                )
            }
        }
    }
}

do {
    // Pathological case: only the very first index is preferred. Snapping to it
    // every time would degrade to a linear scan, so the budget guard must refuse
    // and fall back to midpoints — without losing exactness.
    let size = 40
    let bucket = Array((0..<size).reversed())
    for allowance in [0, 2] {
        for trueRank in 0...size {
            let result = simulatePlacement(
                trueRank: trueRank, bucket: bucket, preferred: [0], ceiling: 64, allowance: allowance
            )
            checkEqual(
                result.index, trueRank,
                "single preferred index at 0 (allowance \(allowance)), rank \(trueRank)"
            )
        }
    }
}

do {
    // The allowance should actually buy more same-genre questions. With a sparse
    // genre spread, allowance 2 must produce strictly more genre-matched pivots in
    // aggregate than allowance 0.
    let size = 60
    let bucket = Array((0..<size).reversed())
    let preferred = Set((0..<size).filter { $0 % 5 == 0 })
    var matchedWithout = 0
    var matchedWith = 0
    for trueRank in 0...size {
        matchedWithout += simulatePlacement(
            trueRank: trueRank, bucket: bucket, preferred: preferred, ceiling: 64, allowance: 0
        ).preferredPivots
        matchedWith += simulatePlacement(
            trueRank: trueRank, bucket: bucket, preferred: preferred, ceiling: 64, allowance: 2
        ).preferredPivots
    }
    check(
        matchedWith > matchedWithout,
        "allowance should increase same-genre comparisons (\(matchedWith) vs \(matchedWithout))"
    )
}

do {
    // The allowance must not inflate the budget for trivial buckets.
    let empty = RankingSession(bucketCount: 0, extraComparisonAllowance: 2)
    checkEqual(empty.maxComparisons, 0, "an empty bucket asks nothing even with an allowance")
    check(empty.isFinished, "an empty bucket is immediately finished")
    let single = RankingSession(bucketCount: 1, extraComparisonAllowance: 2)
    checkEqual(single.maxComparisons, 3, "allowance extends a real search")
}

// MARK: - ScoreCalculator: bands

do {
    for sentiment in Sentiment.allCases {
        let band = sentiment.band
        check(band.lower < band.upper, "\(sentiment) band must be non-empty")
    }
    // Bands must not overlap, and must rank in the right order.
    check(Sentiment.disliked.band.upper < Sentiment.fine.band.lower, "disliked band sits below fine")
    check(Sentiment.fine.band.upper < Sentiment.liked.band.lower, "fine band sits below liked")
    checkEqual(Sentiment.liked.band.upper, 10.0, "top of the liked band is 10")
    checkEqual(Sentiment.disliked.band.lower, 0.0, "bottom of the disliked band is 0")
}

// MARK: - ScoreCalculator: monotonicity

do {
    // Within a bucket, a better rank must never score lower than a worse rank.
    for sentiment in Sentiment.allCases {
        for count in 1...60 {
            let scores = ScoreCalculator.scores(forBucketSize: count, in: sentiment)
            checkEqual(scores.count, count, "\(sentiment): expected \(count) scores")
            for i in 1..<max(count, 2) where count > 1 {
                check(
                    scores[i - 1] >= scores[i],
                    "\(sentiment) count \(count): rank \(i-1) (\(scores[i-1])) must score >= rank \(i) (\(scores[i]))"
                )
            }
            for (i, score) in scores.enumerated() {
                check(
                    score >= sentiment.band.lower - 0.001 && score <= sentiment.band.upper + 0.001,
                    "\(sentiment) count \(count) rank \(i): score \(score) escaped its band"
                )
            }
        }
    }
}

// MARK: - ScoreCalculator: confidence widening

do {
    // A single entry sits at the middle of its band, not at the top.
    let solo = ScoreCalculator.score(rank: 0, of: 1, in: .liked)
    checkEqual(solo, 8.4, "a lone loved entry scores mid-band")
    check(solo < 10.0, "one entry does not earn a perfect 10")

    // Two entries stay close together.
    let pairTop = ScoreCalculator.score(rank: 0, of: 2, in: .liked)
    let pairBottom = ScoreCalculator.score(rank: 1, of: 2, in: .liked)
    check(pairTop > pairBottom, "two entries still order correctly")
    check(pairTop - pairBottom < 1.5, "a two-entry bucket should not span the whole band, spanned \(pairTop - pairBottom)")

    // A full bucket uses the whole band.
    let fullTop = ScoreCalculator.score(rank: 0, of: 10, in: .liked)
    let fullBottom = ScoreCalculator.score(rank: 9, of: 10, in: .liked)
    checkEqual(fullTop, 10.0, "the best of ten loved entries scores 10.0")
    checkEqual(fullBottom, 6.8, "the worst of ten loved entries sits at the band floor")

    // The spread must widen monotonically with bucket size.
    var previousSpread = -1.0
    for count in 2...20 {
        let scores = ScoreCalculator.scores(forBucketSize: count, in: .liked)
        let spread = scores.first! - scores.last!
        check(spread >= previousSpread - 0.001, "spread should not shrink as count grows (count \(count))")
        previousSpread = spread
    }
}

do {
    // Confidence is clamped and sane.
    checkEqual(ScoreCalculator.confidence(forBucketSize: 0), 0, "no entries, no confidence")
    checkEqual(ScoreCalculator.confidence(forBucketSize: 1), 0, "one entry, no confidence")
    checkEqual(ScoreCalculator.confidence(forBucketSize: 10), 1.0, "ten entries earns full confidence")
    checkEqual(ScoreCalculator.confidence(forBucketSize: 500), 1.0, "confidence never exceeds 1")
}

do {
    // Out-of-range ranks clamp instead of producing nonsense.
    let low = ScoreCalculator.score(rank: -5, of: 10, in: .fine)
    let high = ScoreCalculator.score(rank: 99, of: 10, in: .fine)
    checkEqual(low, ScoreCalculator.score(rank: 0, of: 10, in: .fine), "negative rank clamps to best")
    checkEqual(high, ScoreCalculator.score(rank: 9, of: 10, in: .fine), "oversized rank clamps to worst")
    let empty = ScoreCalculator.score(rank: 0, of: 0, in: .fine)
    checkEqual(empty, Sentiment.fine.band.midpoint, "empty bucket returns the band midpoint")
}

// MARK: - Cross-bucket ordering

do {
    // Every loved score must beat every fine score, which must beat every disliked
    // score — regardless of bucket sizes. This is what makes the global list sane.
    for likedCount in [1, 3, 10, 40] {
        for fineCount in [1, 3, 10, 40] {
            for dislikedCount in [1, 3, 10, 40] {
                let liked = ScoreCalculator.scores(forBucketSize: likedCount, in: .liked)
                let fine = ScoreCalculator.scores(forBucketSize: fineCount, in: .fine)
                let disliked = ScoreCalculator.scores(forBucketSize: dislikedCount, in: .disliked)
                check(
                    liked.min()! > fine.max()!,
                    "worst loved (\(liked.min()!)) must beat best fine (\(fine.max()!))"
                )
                check(
                    fine.min()! > disliked.max()!,
                    "worst fine (\(fine.min()!)) must beat best disliked (\(disliked.max()!))"
                )
            }
        }
    }
}

// MARK: - Taxonomy sanity

do {
    checkEqual(MediaList.tv.primaryKind, MediaKind.tvShow, "TV list ranks shows by default")
    check(MediaList.tv.kinds.contains(.tvSeason), "TV list must accept seasons for later")
    checkEqual(Sentiment.ranked.map(\.globalOrder), [0, 1, 2], "sentiments are ordered best-first")
    checkEqual(Sentiment.ranked.count, Sentiment.allCases.count, "ranked covers every sentiment")
}

// MARK: - ImportParser: plain lists

do {
    let titles = ImportParser.parse("""
    The Wire
    Severance
    Breaking Bad
    """)
    checkEqual(titles.count, 3, "three plain lines yield three titles")
    checkEqual(titles.map(\.title), ["The Wire", "Severance", "Breaking Bad"], "order preserved")
    check(titles.allSatisfy { $0.year == nil }, "no years present")
}

do {
    // Blank lines, stray whitespace, and trailing newlines are noise.
    let titles = ImportParser.parse("\n\n  The Wire  \n\n\nSeverance\n   \n")
    checkEqual(titles.map(\.title), ["The Wire", "Severance"], "blank lines and padding ignored")
}

do {
    checkEqual(ImportParser.parse("").count, 0, "empty input yields nothing")
    checkEqual(ImportParser.parse("   \n\n  ").count, 0, "whitespace-only input yields nothing")
}

// MARK: - ImportParser: list decoration

do {
    let titles = ImportParser.parse("""
    1. The Wire
    2) Severance
    3: Breaking Bad
    - Mad Men
    * Fleabag
    • Atlanta
    """)
    checkEqual(
        titles.map(\.title),
        ["The Wire", "Severance", "Breaking Bad", "Mad Men", "Fleabag", "Atlanta"],
        "numbered and bulleted decoration stripped"
    )
}

do {
    // A numeric title must survive.
    checkEqual(ImportParser.parse("1984").map(\.title), ["1984"], "a bare year-like title is kept")
    checkEqual(ImportParser.parse("24").map(\.title), ["24"], "the show 24 is not a list marker")
    checkEqual(ImportParser.parse("30 Rock").map(\.title), ["30 Rock"], "leading number kept when part of title")
    checkEqual(ImportParser.parse("9-1-1").map(\.title), ["9-1-1"], "hyphenated numeric title kept")
}

do {
    // A hyphen that belongs to the title isn't a bullet.
    checkEqual(ImportParser.stripListMarker("-The Wire"), "The Wire", "bare hyphen bullet stripped")
    checkEqual(ImportParser.stripListMarker("- The Wire"), "The Wire", "hyphen-space bullet stripped")
}

// MARK: - ImportParser: years

do {
    let titles = ImportParser.parse("""
    The Wire (2002)
    Severance [2022]
    Breaking Bad 2008
    """)
    checkEqual(titles.map(\.title), ["The Wire", "Severance", "Breaking Bad"], "years split off titles")
    checkEqual(titles.map(\.year), [2002, 2022, 2008], "years captured")
}

do {
    // Parenthetical text that isn't a year stays part of the title.
    let titles = ImportParser.parse("The Office (US)")
    checkEqual(titles.map(\.title), ["The Office (US)"], "non-year parenthetical preserved")
    checkEqual(titles.first?.year, Int?.none, "no year parsed from (US)")
}

do {
    checkEqual(ImportParser.parseYear("2002"), 2002, "four digits parse")
    checkEqual(ImportParser.parseYear("02"), Int?.none, "two digits rejected")
    checkEqual(ImportParser.parseYear("20022"), Int?.none, "five digits rejected")
    checkEqual(ImportParser.parseYear("abcd"), Int?.none, "letters rejected")
    checkEqual(ImportParser.parseYear("1200"), Int?.none, "implausibly early year rejected")
    checkEqual(ImportParser.parseYear(" 1999 "), 1999, "padding tolerated")
}

do {
    // Numbered list plus a year on the same line.
    let titles = ImportParser.parse("12. Twin Peaks (1990)")
    checkEqual(titles.map(\.title), ["Twin Peaks"], "marker and year both stripped")
    checkEqual(titles.map(\.year), [1990], "year kept from decorated line")
}

// MARK: - ImportParser: CSV

do {
    // A Letterboxd-style export.
    let titles = ImportParser.parse("""
    Date,Name,Year,Letterboxd URI
    2024-01-05,Past Lives,2023,https://boxd.it/abc
    2024-02-11,Aftersun,2022,https://boxd.it/def
    """)
    checkEqual(titles.map(\.title), ["Past Lives", "Aftersun"], "CSV title column found")
    checkEqual(titles.map(\.year), [2023, 2022], "CSV year column used")
}

do {
    // Titles containing commas must survive quoting.
    let titles = ImportParser.parse("""
    Title,Year
    "Crouching Tiger, Hidden Dragon",2000
    "Hello, Goodbye",2019
    """)
    checkEqual(
        titles.map(\.title),
        ["Crouching Tiger, Hidden Dragon", "Hello, Goodbye"],
        "quoted commas kept inside the field"
    )
    checkEqual(titles.map(\.year), [2000, 2019], "years still read correctly")
}

do {
    // Escaped quotes inside a quoted field.
    let fields = ImportParser.splitCSVRow("\"He said \"\"hi\"\"\",2020")
    checkEqual(fields.count, 2, "escaped quotes don't split the field")
    checkEqual(fields[0], "He said \"hi\"", "escaped quotes unescaped")
}

do {
    // Header naming varies between services.
    for header in ["Title", "Name", "Show", "Series"] {
        let titles = ImportParser.parse("\(header)\nThe Wire")
        checkEqual(titles.map(\.title), ["The Wire"], "single-column CSV with header '\(header)' still parses as plain")
    }
}

do {
    // A CSV with no recognisable title column shouldn't silently drop everything;
    // it falls back to treating lines as titles.
    let titles = ImportParser.parse("""
    Foo,Bar
    alpha,beta
    """)
    check(!titles.isEmpty, "unrecognised CSV falls back rather than returning nothing")
}

do {
    // Comma-containing single line must not be mistaken for CSV.
    let titles = ImportParser.parse("Bob's Burgers, Archer")
    checkEqual(titles.count, 1, "one line without a header is one title, not CSV")
}

do {
    // A CSV row missing the title column is skipped, not crashed on.
    let titles = ImportParser.parse("""
    Name,Year
    The Wire,2002

    ,2010
    """)
    checkEqual(titles.map(\.title), ["The Wire"], "rows with an empty title are dropped")
}

// MARK: - ImportParser: dedupe

do {
    let titles = ImportParser.parse("""
    The Wire
    the wire
    THE WIRE
    Severance
    """)
    checkEqual(titles.map(\.title), ["The Wire", "Severance"], "case-insensitive duplicates removed")
}

do {
    // When a duplicate carries a year and the first didn't, keep the richer one.
    let titles = ImportParser.parse("""
    The Wire
    The Wire (2002)
    """)
    checkEqual(titles.count, 1, "duplicate collapsed")
    checkEqual(titles.first?.year, 2002, "the year-bearing duplicate wins")
}

do {
    // Order must follow first appearance.
    let titles = ImportParser.parse("Zulu\nAlpha\nZulu\nMike")
    checkEqual(titles.map(\.title), ["Zulu", "Alpha", "Mike"], "first-appearance order preserved")
}

// MARK: - ImportParser: scale

do {
    // A big paste should parse without pathological behaviour.
    let lines = (1...500).map { "Show Number \($0) (20\(String(format: "%02d", $0 % 25)))" }
    let titles = ImportParser.parse(lines.joined(separator: "\n"))
    checkEqual(titles.count, 500, "500 distinct lines all parse")
    check(titles.allSatisfy { $0.year != nil }, "every year parsed in bulk")
    check(titles.allSatisfy { !$0.title.contains("(") }, "no stray parens left in bulk titles")
}

// MARK: - TitleMatcher: normalization

do {
    checkEqual(TitleMatcher.normalize("The Office"), "office", "leading article dropped")
    checkEqual(TitleMatcher.normalize("the office"), "office", "case folded")
    checkEqual(TitleMatcher.normalize("Office, The"), "office", "sort-order title normalized")
    checkEqual(TitleMatcher.normalize("Bob's Burgers"), "bobs burgers", "punctuation removed")
    checkEqual(TitleMatcher.normalize("Amélie"), "amelie", "diacritics folded")
    checkEqual(TitleMatcher.normalize("  Fargo   "), "fargo", "whitespace collapsed")
    checkEqual(TitleMatcher.normalize("9-1-1"), "9 1 1", "digits preserved")
    checkEqual(TitleMatcher.normalize("A Man on the Inside"), "man on the inside", "only leading article dropped")
    checkEqual(TitleMatcher.normalize(""), "", "empty stays empty")
    checkEqual(TitleMatcher.normalize("!!!"), "", "punctuation-only normalizes to empty")
}

do {
    // Equivalent spellings must collide.
    let variants = ["The Wire", "the wire", "THE WIRE", "Wire, The", "  The   Wire  "]
    let normalized = Set(variants.map(TitleMatcher.normalize))
    checkEqual(normalized.count, 1, "all spellings of The Wire normalize alike: \(normalized)")
}

// MARK: - TitleMatcher: confidence

func makeResult(_ title: String, year: Int?, relevance: Double = 1) -> SearchResult {
    SearchResult(
        id: "test:\(title):\(year ?? 0)",
        kind: .tvShow,
        title: title,
        year: year,
        overview: "",
        genres: [],
        credit: "",
        artworkURLString: nil,
        relevance: relevance
    )
}

func makeImported(_ title: String, year: Int? = nil) -> ImportedTitle {
    ImportedTitle(title: title, year: year, sourceLine: title)
}

do {
    // Title matches, no year supplied — nothing to contradict it.
    checkEqual(
        TitleMatcher.confidence(of: makeResult("The Wire", year: 2002), for: makeImported("The Wire")),
        .exact,
        "title match with no expected year is exact"
    )
    // Title and year both match.
    checkEqual(
        TitleMatcher.confidence(of: makeResult("The Wire", year: 2002), for: makeImported("The Wire", year: 2002)),
        .exact,
        "title and year match is exact"
    )
    // Year off by one is tolerated.
    checkEqual(
        TitleMatcher.confidence(of: makeResult("The Wire", year: 2002), for: makeImported("The Wire", year: 2003)),
        .exact,
        "a year off by one still counts as exact"
    )
    // Year badly wrong — probably a remake.
    checkEqual(
        TitleMatcher.confidence(of: makeResult("The Office", year: 2005), for: makeImported("The Office", year: 2001)),
        .likely,
        "same title, distant year is only likely"
    )
}

do {
    // Substring relationships.
    checkEqual(
        TitleMatcher.confidence(of: makeResult("Fargo: Season 1", year: 2014), for: makeImported("Fargo", year: 2014)),
        .likely,
        "subtitle plus matching year is likely"
    )
    checkEqual(
        TitleMatcher.confidence(of: makeResult("Fargo: Season 1", year: 2014), for: makeImported("Fargo")),
        .uncertain,
        "subtitle without a year to corroborate is uncertain"
    )
    checkEqual(
        TitleMatcher.confidence(of: makeResult("Breaking Bad", year: 2008), for: makeImported("The Wire")),
        .none,
        "unrelated titles do not match"
    )
}

do {
    // Empty or punctuation-only input can't match anything.
    checkEqual(
        TitleMatcher.confidence(of: makeResult("The Wire", year: 2002), for: makeImported("???")),
        .none,
        "unnormalizable query matches nothing"
    )
}

// MARK: - TitleMatcher: ranking

do {
    // Best confidence wins regardless of catalogue order.
    let results = [
        makeResult("Fargo: Season 1", year: 2014, relevance: 99),
        makeResult("Fargo", year: 1996, relevance: 5),
    ]
    let ranked = TitleMatcher.rank(results, for: makeImported("Fargo", year: 1996))
    checkEqual(ranked.best, .exact, "an exact match is found")
    checkEqual(ranked.ordered.first?.year, 1996, "the exact match sorts first despite lower relevance")
    checkEqual(ranked.ordered.count, 2, "all results retained as alternatives")
}

do {
    // Within equal confidence, popularity breaks the tie.
    let results = [
        makeResult("The Wire", year: 2002, relevance: 3),
        makeResult("The Wire", year: 2002, relevance: 50),
    ]
    let ranked = TitleMatcher.rank(results, for: makeImported("The Wire"))
    checkEqual(ranked.ordered.first?.relevance, 50, "more popular exact match wins the tie")
}

do {
    // The real failure this tie-break exists for: MusicBrainz scores a 2004
    // tribute album identically to The Beatles' 1967 original, because its score
    // is text relevance rather than popularity. Oldest release should win.
    let results = [
        makeResult("Sgt. Pepper's Lonely Hearts Club Band", year: 2004, relevance: 100),
        makeResult("Sgt. Pepper's Lonely Hearts Club Band", year: 1967, relevance: 100),
    ]
    let ranked = TitleMatcher.rank(results, for: makeImported("Sgt. Pepper's Lonely Hearts Club Band"))
    checkEqual(ranked.ordered.first?.year, 1967, "the original beats the tribute album")
    checkEqual(ranked.best, .exact, "still an exact match")
}

do {
    // Relevance must still outrank recency — TMDB popularity is real signal.
    let results = [
        makeResult("Fargo", year: 2014, relevance: 90),
        makeResult("Fargo", year: 1996, relevance: 10),
    ]
    let ranked = TitleMatcher.rank(results, for: makeImported("Fargo"))
    checkEqual(ranked.ordered.first?.year, 2014, "popularity outranks the year tie-break")
}

do {
    // A yearless result must not win a tie by default.
    let results = [
        makeResult("Unknown Album", year: nil, relevance: 50),
        makeResult("Unknown Album", year: 1990, relevance: 50),
    ]
    let ranked = TitleMatcher.rank(results, for: makeImported("Unknown Album"))
    checkEqual(ranked.ordered.first?.year, 1990, "a dated result beats an undated one in a tie")
}

do {
    let empty = TitleMatcher.rank([], for: makeImported("Anything"))
    checkEqual(empty.best, .none, "no results means no confidence")
    check(empty.ordered.isEmpty, "no results means no options")
}

do {
    // A pile of irrelevant results must report no match rather than picking one.
    let results = [makeResult("Succession", year: 2018), makeResult("Barry", year: 2018)]
    let ranked = TitleMatcher.rank(results, for: makeImported("The Sopranos", year: 1999))
    checkEqual(ranked.best, .none, "irrelevant results report no match")
    check(ranked.best.needsReview, "a no-match result must be flagged for review")
}

do {
    check(MatchConfidence.exact.needsReview == false, "exact matches don't need review")
    check(MatchConfidence.likely.needsReview == false, "likely matches don't need review")
    check(MatchConfidence.uncertain.needsReview, "uncertain matches need review")
    check(MatchConfidence.none.needsReview, "no-match needs review")
}

// MARK: - Report

if failures.isEmpty {
    print("✅ all \(checksRun) checks passed")
} else {
    print("❌ \(failures.count) of \(checksRun) checks failed:")
    for failure in failures.prefix(40) { print("   • \(failure)") }
    if failures.count > 40 { print("   … and \(failures.count - 40) more") }
    exit(1)
}
