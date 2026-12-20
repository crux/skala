import Foundation

// The music catalogues behind the Catalogue interface (Recording.swift). Each
// one only searches and reads its answer; the Match rule decides for all of
// them. The parse functions take no network, for the tests.

/// Apple's iTunes Search API. Free, without an account or a key, about 20
/// requests a minute. Apple made it to find content in its stores; the link of
/// a recording points to Apple Music. Best hit rate in the test of 2026-12-20.
nonisolated struct ITunesCatalogue: Catalogue {
    let name = "iTunes"
    private static let pace = Pace(seconds: 3)

    func search(artist: String, title: String) async throws -> [Recording] {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(Match.searchTitle(title))"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US"),
        ]
        guard let url = components?.url else { return [] }
        await Self.pace.turn()
        return try Self.parse(try await Catalogues.get(url, from: name))
    }

    static func parse(_ data: Data) throws -> [Recording] {
        struct Answer: Decodable { let results: [Song] }
        struct Song: Decodable {
            let artistName: String?
            let trackName: String?
            let collectionName: String?
            let collectionArtistName: String?
            let releaseDate: String?
            let artworkUrl100: String?
            let trackViewUrl: String?
        }
        let songs = try JSONDecoder().decode(Answer.self, from: data).results
        let found = songs.compactMap { song -> (Recording, compilation: Bool)? in
            guard let artist = song.artistName, let title = song.trackName else { return nil }
            let recording = Recording(
                artist: artist, title: title, album: song.collectionName,
                year: song.releaseDate.flatMap { Int($0.prefix(4)) },
                artwork: song.artworkUrl100.flatMap { URL(string: $0.replacingOccurrences(of: "100x100bb", with: "600x600bb")) },
                link: song.trackViewUrl.flatMap(withoutTracking),
                catalogue: "iTunes")
            let compilation = song.collectionArtistName.map { $0 != artist } ?? false
            return (recording, compilation)
        }
        // The artist's own releases before compilations.
        return found.filter { !$0.compilation }.map(\.0) + found.filter(\.compilation).map(\.0)
    }

    /// Apple adds "uo=4" to its links; the recording does not need it.
    private static func withoutTracking(_ text: String) -> URL? {
        guard var components = URLComponents(string: text) else { return nil }
        components.queryItems = components.queryItems?.filter { $0.name != "uo" }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        return components.url
    }
}

/// Deezer's public API. Free, without an account or a key for a search; Deezer
/// publishes no terms for that use. All nine test tracks found on 2026-12-20.
nonisolated struct DeezerCatalogue: Catalogue {
    let name = "Deezer"
    private static let pace = Pace(seconds: 0.5)

    func search(artist: String, title: String) async throws -> [Recording] {
        var components = URLComponents(string: "https://api.deezer.com/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: "\(artist) \(Match.searchTitle(title))"),
            URLQueryItem(name: "limit", value: "10"),
        ]
        guard let url = components?.url else { return [] }
        await Self.pace.turn()
        return try Self.parse(try await Catalogues.get(url, from: name))
    }

    static func parse(_ data: Data) throws -> [Recording] {
        struct Answer: Decodable {
            let data: [Track]?
            let error: Problem?
        }
        struct Problem: Decodable { let code: Int? }
        struct Track: Decodable {
            let title: String?
            let link: String?
            let artist: Artist?
            let album: Album?
        }
        struct Artist: Decodable { let name: String? }
        struct Album: Decodable {
            let title: String?
            let cover_xl: String?
        }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        // Deezer answers 200 with an error object, for example at its quota.
        if let problem = answer.error { throw AdapterError.http("Deezer", problem.code ?? 0) }
        return (answer.data ?? []).compactMap { track in
            guard let artist = track.artist?.name, let title = track.title else { return nil }
            return Recording(artist: artist, title: title, album: track.album?.title,
                             artwork: track.album?.cover_xl.flatMap { URL(string: $0) },
                             link: track.link.flatMap { URL(string: $0) }, catalogue: "Deezer")
        }
    }
}

/// MusicBrainz with the Cover Art Archive: open data (CC0), one request a
/// second, an honest client name required. Last in line: on 2026-12-20 it
/// answered most requests with 503, and a recording has many releases.
nonisolated struct MusicBrainzCatalogue: Catalogue {
    let name = "MusicBrainz"
    private static let pace = Pace(seconds: 1.1)

    func search(artist: String, title: String) async throws -> [Recording] {
        func term(_ text: String) -> String { text.filter { $0 != "\"" && $0 != "\\" } }
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/recording")
        components?.queryItems = [
            URLQueryItem(name: "query", value: "recording:\"\(term(Match.searchTitle(title)))\" AND artist:\"\(term(artist))\""),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        guard let url = components?.url else { return [] }
        await Self.pace.turn()
        return try Self.parse(try await Catalogues.get(url, from: name))
    }

    static func parse(_ data: Data) throws -> [Recording] {
        struct Answer: Decodable { let recordings: [Item]? }
        struct Item: Decodable {
            let id: String
            let title: String?
            let credits: [Credit]?
            let firstRelease: String?
            let releases: [Release]?
            enum CodingKeys: String, CodingKey {
                case id, title, releases
                case credits = "artist-credit"
                case firstRelease = "first-release-date"
            }
        }
        struct Credit: Decodable {
            let name: String?
            let joinphrase: String?
        }
        struct Release: Decodable {
            let title: String?
            let status: String?
            let group: Group?
            enum CodingKeys: String, CodingKey {
                case title, status
                case group = "release-group"
            }
        }
        struct Group: Decodable {
            let id: String?
            let primaryType: String?
            let secondaryTypes: [String]?
            enum CodingKeys: String, CodingKey {
                case id
                case primaryType = "primary-type"
                case secondaryTypes = "secondary-types"
            }
        }
        let items = try JSONDecoder().decode(Answer.self, from: data).recordings ?? []
        return items.compactMap { item in
            guard let title = item.title, let credits = item.credits, !credits.isEmpty else { return nil }
            let artist = credits.map { ($0.name ?? "") + ($0.joinphrase ?? "") }.joined()
            // An official album, single or EP of the artist, not a compilation.
            let releases = item.releases ?? []
            let release = releases.first {
                $0.status == "Official" && ["Album", "Single", "EP"].contains($0.group?.primaryType ?? "")
                    && ($0.group?.secondaryTypes ?? []).isEmpty
            } ?? releases.first
            return Recording(
                artist: artist, title: title, album: release?.title,
                year: item.firstRelease.flatMap { Int($0.prefix(4)) },
                artwork: release?.group?.id.flatMap { URL(string: "https://coverartarchive.org/release-group/\($0)/front-500") },
                link: URL(string: "https://musicbrainz.org/recording/\(item.id)"),
                catalogue: "MusicBrainz")
        }
    }
}
