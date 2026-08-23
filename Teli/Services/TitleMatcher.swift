import Foundation

/// How confident we are that a catalogue hit is the title the user meant.
///
/// Drives the review screen: exact and likely matches are pre-selected, anything
/// weaker is flagged so the user looks at it before importing.
enum MatchConfidence: Int, Comparable, Sendable {
    case none = 0
    case uncertain = 1
    case likely = 2
    case exact = 3

    static func < (lhs: MatchConfidence, rhs: MatchConfidence) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var needsReview: Bool { self <= .uncertain }

    var label: String {
        switch self {
        case .exact: return "Exact"
        case .likely: return "Likely"
        case .uncertain: return "Check this"
        case .none: return "No match"
        }
    }
}

/// Compares a user-typed title against catalogue results.
///
/// Pure Foundation, so it's covered by the offline test suite.
enum TitleMatcher {

    /// Lowercase, strip accents and punctuation, drop a leading article, and
    /// collapse whitespace — so "The Office", "the office", and "Office, The"
    /// all compare equal.
    static func normalize(_ title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)

        // Handle "Office, The" style sort-order titles before stripping punctuation.
        var working = folded
        for article in ["the", "a", "an"] {
            let suffix = ", \(article)"
            if working.hasSuffix(suffix) {
                working = article + " " + String(working.dropLast(suffix.count))
                break
            }
        }

        // Apostrophes are dropped rather than spaced, so "Bob's" matches "Bobs".
        // Every other separator becomes a space so "9-1-1" keeps its structure.
        let apostrophes: Set<Character> = ["'", "\u{2019}", "\u{02BC}", "`"]
        let allowed = working.compactMap { character -> Character? in
            if character.isLetter || character.isNumber { return character }
            if apostrophes.contains(character) { return nil }
            return " "
        }
        var normalized = String(allowed)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")

        for article in ["the ", "a ", "an "] where normalized.hasPrefix(article) {
            normalized = String(normalized.dropFirst(article.count))
            break
        }
        return normalized
    }

    /// Confidence that `result` is what `imported` referred to.
    static func confidence(of result: SearchResult, for imported: ImportedTitle) -> MatchConfidence {
        let wanted = normalize(imported.title)
        let found = normalize(result.title)
        guard !wanted.isEmpty, !found.isEmpty else { return .none }

        let titlesMatch = wanted == found

        // Re-releases and differing regional dates mean a year can legitimately be
        // off by one, so allow a little slack.
        let yearsAgree: Bool
        if let wantedYear = imported.year, let foundYear = result.year {
            yearsAgree = abs(wantedYear - foundYear) <= 1
        } else {
            yearsAgree = false
        }

        if titlesMatch {
            if imported.year == nil { return .exact }
            return yearsAgree ? .exact : .likely
        }

        // One title containing the other covers "Fargo" vs "Fargo: Season 1" and
        // subtitle differences.
        if found.contains(wanted) || wanted.contains(found) {
            return yearsAgree ? .likely : .uncertain
        }

        return .none
    }

    /// Rank results best-first for one imported title, and report the confidence
    /// of the winner.
    ///
    /// Three sort keys, in order:
    ///
    /// 1. **Confidence** — an exact title match always beats a partial one.
    /// 2. **Catalogue relevance** — for TMDB this is genuine popularity, so a
    ///    well-known show beats an obscure one with the same name.
    /// 3. **Earliest release** — the tie-breaker that matters for music.
    ///    MusicBrainz's score is text relevance, not popularity, so a tribute or
    ///    covers album titled "Sgt. Pepper's Lonely Hearts Club Band" scores
    ///    identically to The Beatles' original. Covers and re-recordings come
    ///    after the thing they're covering, so when everything else ties, the
    ///    oldest release is overwhelmingly the one the user meant.
    ///
    /// A result with no year sorts last among ties rather than winning by default.
    static func rank(
        _ results: [SearchResult],
        for imported: ImportedTitle
    ) -> (ordered: [SearchResult], best: MatchConfidence) {
        guard !results.isEmpty else { return ([], .none) }

        let scored = results.map { (result: $0, confidence: confidence(of: $0, for: imported)) }
        let ordered = scored.sorted { lhs, rhs in
            if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }
            if lhs.result.relevance != rhs.result.relevance {
                return lhs.result.relevance > rhs.result.relevance
            }
            return (lhs.result.year ?? .max) < (rhs.result.year ?? .max)
        }
        return (ordered.map(\.result), ordered.first?.confidence ?? .none)
    }
}
