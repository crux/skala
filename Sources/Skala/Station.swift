import Foundation

/// One entry of the station file.
nonisolated struct Station: Codable, Hashable, Identifiable, Sendable {
    var name: String
    var url: URL
    /// Stream titles that are not shown, for example station slogans.
    var ignoreTitles: [String]
    /// Overrides the website that the adapter finds, for Open Website.
    var website: URL?

    var id: URL { url }

    init(name: String, url: URL, ignoreTitles: [String] = [], website: URL? = nil) {
        self.name = name
        self.url = url
        self.ignoreTitles = ignoreTitles
        self.website = website
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        url = try c.decode(URL.self, forKey: .url)
        ignoreTitles = try c.decodeIfPresent([String].self, forKey: .ignoreTitles) ?? []
        website = try c.decodeIfPresent(URL.self, forKey: .website)
    }

    /// The title to show for a raw stream title, or nil when it is empty or ignored.
    func displayTitle(_ raw: String) -> String? {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let ignored = ignoreTitles.contains { $0.caseInsensitiveCompare(title) == .orderedSame }
        return ignored ? nil : title
    }
}

/// One entry of the station list: a station, a static group, or a dynamic group
/// whose channels an adapter lists from a source (design note, "Groups and dynamic lists").
///
///     { "name": "radioeins", "url": "…" }                                    a station
///     { "group": "ARD", "stations": [ … ] }                                   a static group
///     { "group": "Daily", "source": "https://daily.bandcamp.com",
///       "exclude": ["album-of-the-day"] }                                      a dynamic group
nonisolated enum Entry: Decodable, Equatable, Sendable {
    case station(Station)
    case group(name: String, entries: [Entry])
    case dynamic(name: String, source: URL, exclude: [String])

    private enum Keys: String, CodingKey { case group, stations, source, exclude }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        guard let name = try c.decodeIfPresent(String.self, forKey: .group) else {
            self = .station(try Station(from: decoder))
            return
        }
        if let source = try c.decodeIfPresent(URL.self, forKey: .source) {
            self = .dynamic(name: name, source: source, exclude: try c.decodeIfPresent([String].self, forKey: .exclude) ?? [])
        } else {
            self = .group(name: name, entries: try c.decode([Entry].self, forKey: .stations))
        }
    }

    /// The stations of this entry and of its static groups, depth first.
    var stations: [Station] {
        switch self {
        case .station(let station): [station]
        case .group(_, let entries): entries.flatMap(\.stations)
        case .dynamic: []
        }
    }

    /// The dynamic groups in this entry, depth first.
    var sources: [Source] {
        switch self {
        case .station: []
        case .group(_, let entries): entries.flatMap(\.sources)
        case .dynamic(_, let source, let exclude): [Source(url: source, exclude: exclude)]
        }
    }
}

/// The source of a dynamic group.
nonisolated struct Source: Hashable, Sendable {
    let url: URL
    let exclude: [String]
}

/// The top level of `stations.json`.
nonisolated struct StationFile: Decodable, Sendable {
    var stations: [Entry]

    static func decode(_ data: Data) throws -> [Entry] {
        try JSONDecoder().decode(StationFile.self, from: data).stations
    }
}
