import Foundation
import os

/// The generic adapter for any stream with ICY titles.
///
/// Every title is a show value, except the titles in the station's
/// ignoreTitles. It does not split "Artist - Title" into a track: ByteFM
/// uses the same dash in show names ("Electro Royale - Mit Martin Böttcher").
/// The website comes from the stream's icy-url header, unless the station
/// file sets one.
nonisolated struct ICYAdapter: Adapter {
    private static let log = Logger(subsystem: Log.subsystem, category: "icy")

    func matches(_ url: URL) -> Bool { true }

    func resolve(_ station: Station) async throws -> Playable {
        Playable(url: station.url, mode: .live)
    }

    func website(for station: Station) async -> URL? {
        if let website = station.website { return website }
        // AVPlayer does not expose the HTTP headers of a stream, so one short
        // request reads them and stops before the audio data.
        let request = URLRequest(url: station.url, timeoutInterval: 5)
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            bytes.task.cancel()
            let website = Self.website(from: response)
            Self.log.info("website \(website?.absoluteString ?? "none", privacy: .public) for \(station.name, privacy: .public)")
            return website
        } catch {
            Self.log.error("no headers for \(station.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func nowPlaying(for signal: Signal, on station: Station) -> NowPlaying? {
        switch signal {
        case .icyTitle(let raw):
            station.displayTitle(raw).map { NowPlaying(kind: .show, text: $0, guess: Self.guess($0)) }
        }
    }

    /// A title line read as "Artist - Title", for a catalogue to confirm (A6).
    /// ByteFM uses the same dash in show names ("Electro Royale - Mit Martin
    /// Böttcher"), so the line stays a show until a catalogue knows the recording.
    static func guess(_ line: String) -> NowPlaying.Guess? {
        guard let range = line.range(of: " - ") else { return nil }
        let artist = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        let title = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !artist.isEmpty, !title.isEmpty else { return nil }
        return NowPlaying.Guess(artist: artist, title: title)
    }

    /// The icy-url header as a web address. A value without a scheme gets https.
    static func website(from response: URLResponse) -> URL? {
        guard let http = response as? HTTPURLResponse,
              let raw = http.value(forHTTPHeaderField: "icy-url")?.trimmingCharacters(in: .whitespaces),
              !raw.isEmpty
        else { return nil }
        let text = raw.contains("://") ? raw : "https://" + raw
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host() != nil
        else { return nil }
        return url
    }
}
