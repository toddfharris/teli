import Foundation

/// Album metadata from MusicBrainz, with cover art from the Cover Art Archive.
///
/// Chosen over Spotify for the first version because it needs no API key and no
/// OAuth dance. Two things it demands in return:
///
/// - A descriptive `User-Agent`. MusicBrainz returns 403 without one.
/// - Respect for its rate limit (roughly one request per second), which is why
///   search is debounced in the UI.
///
/// We search *release groups* rather than releases, so "Kid A" is one result
/// rather than thirty pressings of it.
struct MusicBrainzClient {

    private static let apiBase = "https://musicbrainz.org/ws/2"
    private static let coverArtBase = "https://coverartarchive.org/release-group"

    /// MusicBrainz asks that this identify the app and give a contact address.
    static let userAgent = "Teli/0.1 ( https://github.com/toddfharris/teli )"

    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func searchAlbums(_ query: String) async throws -> [SearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(string: "\(Self.apiBase)/release-group")!
        components.queryItems = [
            // Restrict to albums and EPs; excludes singles, live bootlegs, etc.
            URLQueryItem(name: "query", value: "\(trimmed) AND (primarytype:album OR primarytype:ep)"),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "25"),
        ]
        guard let url = components.url else { throw SearchError.network("bad URL") }

        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SearchError.network(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 200: break
            case 429, 503: throw SearchError.rateLimited
            default: throw SearchError.network("HTTP \(http.statusCode)")
            }
        }

        do {
            let payload = try JSONDecoder().decode(MBReleaseGroupResponse.self, from: data)
            return payload.releaseGroups.map { $0.asSearchResult() }
        } catch {
            throw SearchError.decoding(error.localizedDescription)
        }
    }

    /// Front cover for a release group. The archive 404s for plenty of albums, so
    /// callers must tolerate a missing image.
    static func coverArtURLString(forReleaseGroupID mbid: String) -> String {
        "\(coverArtBase)/\(mbid)/front-250"
    }
}

// MARK: - Wire format

private struct MBReleaseGroupResponse: Decodable {
    let releaseGroups: [MBReleaseGroup]

    enum CodingKeys: String, CodingKey {
        case releaseGroups = "release-groups"
    }
}

private struct MBReleaseGroup: Decodable {
    let id: String
    let title: String
    let firstReleaseDate: String?
    let primaryType: String?
    let artistCredit: [MBArtistCredit]?
    let tags: [MBTag]?
    let score: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, tags, score
        case firstReleaseDate = "first-release-date"
        case primaryType = "primary-type"
        case artistCredit = "artist-credit"
    }

    func asSearchResult() -> SearchResult {
        let artist = (artistCredit ?? []).map(\.name).joined(separator: ", ")
        let year = firstReleaseDate.flatMap { Int($0.prefix(4)) }

        // MusicBrainz tags are crowd-sourced and noisy; take the most-voted few as
        // genres so they can still drive genre-aware comparisons.
        let genres = (tags ?? [])
            .filter { ($0.count ?? 0) > 0 }
            .sorted { ($0.count ?? 0) > ($1.count ?? 0) }
            .prefix(3)
            .map { $0.name.capitalized }

        return SearchResult(
            id: "mbid:release-group:\(id)",
            kind: .album,
            title: title,
            year: year,
            overview: primaryType ?? "",
            genres: Array(genres),
            credit: artist,
            artworkURLString: MusicBrainzClient.coverArtURLString(forReleaseGroupID: id),
            relevance: Double(score ?? 0)
        )
    }
}

private struct MBArtistCredit: Decodable {
    let name: String
}

private struct MBTag: Decodable {
    let name: String
    let count: Int?
}
