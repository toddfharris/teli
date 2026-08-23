import Foundation

/// One title pulled out of pasted text, before we try to match it to a catalogue.
struct ImportedTitle: Identifiable, Hashable, Sendable {
    let id = UUID()
    let title: String
    let year: Int?

    /// The raw line it came from, so the review screen can show what we misread.
    let sourceLine: String
}

/// Turns a blob of pasted text into a list of titles.
///
/// People paste wildly different things: a bare list of names, a numbered list, a
/// Letterboxd or IMDb CSV export, notes app output with bullets and stray blank
/// lines. Rather than demanding a format, this makes a decent guess and shows the
/// user what it found so they can fix it.
///
/// Pure Foundation, so it's covered by the offline test suite.
enum ImportParser {

    /// Header names that identify the title column in a CSV export.
    private static let titleHeaders = ["title", "name", "show", "movie", "album", "series"]
    private static let yearHeaders = ["year", "release year", "released"]

    /// Parse pasted text into titles, in order, with duplicates removed.
    static func parse(_ text: String) -> [ImportedTitle] {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard !lines.isEmpty else { return [] }

        if isCSV(lines) {
            return dedupe(parseCSV(lines))
        }

        // A single-column export has no commas to detect, so its lone header line
        // would otherwise be imported as a title.
        var plainLines = lines
        if plainLines.count > 1, titleHeaders.contains(normalizeHeader(plainLines[0])) {
            plainLines.removeFirst()
        }
        return dedupe(plainLines.compactMap(parsePlainLine))
    }

    // MARK: - Format detection

    /// Treat the input as CSV only when the first row looks like a header naming a
    /// title column. Guessing based on commas alone would mangle "Bob's Burgers,
    /// Archer" style single lines and titles containing commas.
    private static func isCSV(_ lines: [String]) -> Bool {
        guard lines.count > 1 else { return false }
        let fields = splitCSVRow(lines[0]).map { normalizeHeader($0) }
        guard fields.count > 1 else { return false }
        return fields.contains { titleHeaders.contains($0) }
    }

    private static func normalizeHeader(_ field: String) -> String {
        field.trimmingCharacters(in: .whitespaces).lowercased()
    }

    // MARK: - CSV

    private static func parseCSV(_ lines: [String]) -> [ImportedTitle] {
        let headers = splitCSVRow(lines[0]).map { normalizeHeader($0) }
        guard let titleIndex = headers.firstIndex(where: { titleHeaders.contains($0) }) else {
            return []
        }
        let yearIndex = headers.firstIndex { yearHeaders.contains($0) }

        return lines.dropFirst().compactMap { line in
            let fields = splitCSVRow(line)
            guard titleIndex < fields.count else { return nil }
            let rawTitle = fields[titleIndex].trimmingCharacters(in: .whitespaces)
            guard !rawTitle.isEmpty else { return nil }

            // A year column wins over one embedded in the title.
            var year: Int?
            if let yearIndex, yearIndex < fields.count {
                year = parseYear(fields[yearIndex].trimmingCharacters(in: .whitespaces))
            }

            let (cleanTitle, embeddedYear) = extractTrailingYear(from: rawTitle)
            return ImportedTitle(
                title: cleanTitle,
                year: year ?? embeddedYear,
                sourceLine: line
            )
        }
    }

    /// Split one CSV row, honouring double-quoted fields and escaped quotes.
    static func splitCSVRow(_ row: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var insideQuotes = false
        var index = row.startIndex

        while index < row.endIndex {
            let character = row[index]
            if character == "\"" {
                let next = row.index(after: index)
                if insideQuotes, next < row.endIndex, row[next] == "\"" {
                    // Escaped quote inside a quoted field.
                    current.append("\"")
                    index = next
                } else {
                    insideQuotes.toggle()
                }
            } else if character == ",", !insideQuotes {
                fields.append(current)
                current = ""
            } else {
                current.append(character)
            }
            index = row.index(after: index)
        }
        fields.append(current)
        return fields
    }

    // MARK: - Plain lines

    private static func parsePlainLine(_ line: String) -> ImportedTitle? {
        let stripped = stripListMarker(line)
        guard !stripped.isEmpty else { return nil }
        let (title, year) = extractTrailingYear(from: stripped)
        guard !title.isEmpty else { return nil }
        return ImportedTitle(title: title, year: year, sourceLine: line)
    }

    /// Remove "1. ", "2) ", "- ", "* ", "• " and similar list decoration.
    static func stripListMarker(_ line: String) -> String {
        var working = line.trimmingCharacters(in: .whitespaces)

        // Bullets.
        for bullet in ["- ", "* ", "• ", "– ", "— "] {
            if working.hasPrefix(bullet) {
                working = String(working.dropFirst(bullet.count))
                return working.trimmingCharacters(in: .whitespaces)
            }
        }
        // A bare bullet with no space, e.g. "-The Wire".
        for bullet in ["-", "*", "•"] where working.hasPrefix(bullet) {
            let remainder = String(working.dropFirst())
            // Don't eat a leading hyphen that's part of the title itself.
            if remainder.first?.isLetter == true || remainder.first?.isNumber == true {
                return remainder.trimmingCharacters(in: .whitespaces)
            }
        }

        // Numbered prefixes: digits followed by . ) : or a plain space.
        let digits = working.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 4 {
            let rest = working.dropFirst(digits.count)
            if let separator = rest.first, ".):".contains(separator) {
                let remainder = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
                // "1984" alone is a title, not a numbered entry.
                if !remainder.isEmpty { return remainder }
            }
        }

        return working
    }

    /// Pull a trailing year out of "Title (2002)", "Title [2002]", or "Title 2002".
    static func extractTrailingYear(from raw: String) -> (title: String, year: Int?) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)

        // Bracketed forms are unambiguous.
        for (open, close) in [("(", ")"), ("[", "]")] where trimmed.hasSuffix(close) {
            if let openIndex = trimmed.lastIndex(of: Character(open)) {
                let inner = trimmed[trimmed.index(after: openIndex)..<trimmed.index(before: trimmed.endIndex)]
                if let year = parseYear(String(inner)) {
                    let title = String(trimmed[trimmed.startIndex..<openIndex])
                        .trimmingCharacters(in: .whitespaces)
                    if !title.isEmpty { return (title, year) }
                }
            }
        }

        // A bare trailing year, but only when something precedes it — otherwise
        // "1984" is the title.
        let parts = trimmed.split(separator: " ")
        if parts.count > 1, let year = parseYear(String(parts[parts.count - 1])) {
            let title = parts.dropLast().joined(separator: " ")
            if !title.isEmpty { return (title, year) }
        }

        return (trimmed, nil)
    }

    /// A plausible release year, or nil.
    static func parseYear(_ text: String) -> Int? {
        let cleaned = text.trimmingCharacters(in: .whitespaces)
        guard cleaned.count == 4, cleaned.allSatisfy(\.isNumber), let value = Int(cleaned) else {
            return nil
        }
        // Wide enough for film history, narrow enough to reject stray numbers.
        return (1870...2100).contains(value) ? value : nil
    }

    // MARK: - Dedupe

    /// Remove repeats case-insensitively, keeping the first occurrence — and
    /// preferring the one that carries a year.
    private static func dedupe(_ titles: [ImportedTitle]) -> [ImportedTitle] {
        var seen: [String: Int] = [:]
        var result: [ImportedTitle] = []
        for title in titles {
            let key = title.title.lowercased()
            if let existingIndex = seen[key] {
                // Upgrade the kept entry if this duplicate knows the year.
                if result[existingIndex].year == nil, title.year != nil {
                    result[existingIndex] = title
                }
                continue
            }
            seen[key] = result.count
            result.append(title)
        }
        return result
    }
}
