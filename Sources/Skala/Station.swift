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

/// The top level of `stations.json`.
nonisolated struct StationFile: Codable, Sendable {
    var stations: [Station]

    static func decode(_ data: Data) throws -> [Station] {
        try JSONDecoder().decode(StationFile.self, from: data).stations
    }
}

nonisolated extension Array where Element == Station {
    /// The station `offset` places after `current`, wrapping at both ends.
    /// Without a current station, the first station.
    func neighbor(of current: Station?, offset: Int) -> Station? {
        guard !isEmpty else { return nil }
        guard let current, let index = firstIndex(where: { $0.url == current.url }) else {
            return first
        }
        let next = (index + offset) % count
        return self[next < 0 ? next + count : next]
    }
}
