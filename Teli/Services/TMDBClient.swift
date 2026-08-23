import Foundation

/// TV and movie metadata from The Movie Database.
///
/// Requires a free API key (themoviedb.org → Settings → API). The key is stored
/// in the keychain, not in source.
struct TMDBClient {

    static let imageBase = "https://image.tmdb.org/t/p/w342"
    private static let apiBase = "https://api.themoviedb.org/3"

    let apiKey: String
    let session: URLSession

    init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    /// Search shows or movies. `kind` decides the endpoint.
    func search(_ query: String, kind: MediaKind) async throws -> [SearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard !apiKey.isEmpty else { throw SearchError.missingTMDBKey }

        let path = kind == .movie ? "search/movie" : "search/tv"
        var components = URLComponents(string: "\(Self.apiBase)/\(path)")!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "page", value: "1"),
        ]
        guard let url = components.url else { throw SearchError.network("bad URL") }

        let (data, response) = try await load(url)
        if let http = response as? HTTPURLResponse {
            switch http.statusCode {
            case 200: break
            case 401: throw SearchError.missingTMDBKey
            case 429: throw SearchError.rateLimited
            default: throw SearchError.network("HTTP \(http.statusCode)")
            }
        }

        do {
            let payload = try JSONDecoder().decode(TMDBSearchResponse.self, from: data)
            return payload.results
                .map { $0.asSearchResult(kind: kind) }
                .sorted { $0.relevance > $1.relevance }
        } catch {
            throw SearchError.decoding(error.localizedDescription)
        }
    }

    private func load(_ url: URL) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(from: url)
        } catch {
            throw SearchError.network(error.localizedDescription)
        }
    }
}

// MARK: - Wire format

private struct TMDBSearchResponse: Decodable {
    let results: [TMDBResult]
}

private struct TMDBResult: Decodable {
    let id: Int
    let name: String?          // TV
    let title: String?         // Movie
    let overview: String?
    let posterPath: String?
    let firstAirDate: String?  // TV
    let releaseDate: String?   // Movie
    let genreIDs: [Int]?
    let popularity: Double?

    enum CodingKeys: String, CodingKey {
        case id, name, title, overview, popularity
        case posterPath = "poster_path"
        case firstAirDate = "first_air_date"
        case releaseDate = "release_date"
        case genreIDs = "genre_ids"
    }

    func asSearchResult(kind: MediaKind) -> SearchResult {
        let displayTitle = (kind == .movie ? title : name) ?? title ?? name ?? "Untitled"
        let dateString = (kind == .movie ? releaseDate : firstAirDate) ?? ""
        let year = Int(dateString.prefix(4))
        let genres = (genreIDs ?? []).compactMap { TMDBGenres.name(for: $0, kind: kind) }
        let artwork = posterPath.map { "\(TMDBClient.imageBase)\($0)" }

        return SearchResult(
            id: "tmdb:\(kind == .movie ? "movie" : "tv"):\(id)",
            kind: kind,
            title: displayTitle,
            year: year,
            overview: overview ?? "",
            genres: genres,
            credit: genres.first ?? "",
            artworkURLString: artwork,
            relevance: popularity ?? 0
        )
    }
}

// MARK: - Genre names

/// TMDB returns genre *ids* on search results; fetching names would cost an extra
/// request per search. These id lists are stable, so they're inlined.
///
/// Genres matter here beyond display: they drive the genre-aware comparison
/// picking in `RankingStore.genrePreferredIndices`.
enum TMDBGenres {

    static let tv: [Int: String] = [
        10759: "Action & Adventure",
        16: "Animation",
        35: "Comedy",
        99: "Documentary",
        18: "Drama",
        10751: "Family",
        10762: "Kids",
        9648: "Mystery",
        10763: "News",
        10764: "Reality",
        10765: "Sci-Fi & Fantasy",
        10766: "Soap",
        10767: "Talk",
        10768: "War & Politics",
        37: "Western",
    ]

    static let movie: [Int: String] = [
        28: "Action",
        12: "Adventure",
        16: "Animation",
        35: "Comedy",
        80: "Crime",
        99: "Documentary",
        18: "Drama",
        10751: "Family",
        14: "Fantasy",
        36: "History",
        27: "Horror",
        10402: "Music",
        9648: "Mystery",
        10749: "Romance",
        878: "Science Fiction",
        10770: "TV Movie",
        53: "Thriller",
        10752: "War",
        37: "Western",
    ]

    static func name(for id: Int, kind: MediaKind) -> String? {
        kind == .movie ? movie[id] : tv[id]
    }
}
