import Foundation
import os

/// Bandcamp Radio: a series page such as https://bandcamp.com/radio/the-metal-show
/// is a channel.
///
/// Resolve reads the series page, takes the newest show that is not finished,
/// and reads that show's page. It returns the whole show as one signed MP3,
/// with the track list as a timeline. When the show ends, the player marks it
/// finished and resolves again, so the next older show follows, like radio.
///
/// Bandcamp has no official API. The data comes from the `data-blob`
/// attribute of the public pages, which Bandcamp's own web player reads too.
/// If the structure changes, resolve fails with "page format changed".
nonisolated struct BandcampAdapter: Adapter {
    private static let log = Logger(subsystem: Log.subsystem, category: "bandcamp")
    private static let base = URL(string: "https://bandcamp.com")!
    private static let source = "Bandcamp"

    func matches(_ url: URL) -> Bool { Self.series(of: url) != nil }

    func resolve(_ station: Station) async throws -> Playable {
        try await resolve(station, fromStart: false)
    }

    /// The newest show, heard or not.
    func resolveFromStart(_ station: Station) async throws -> Playable {
        try await resolve(station, fromStart: true)
    }

    private func resolve(_ station: Station, fromStart: Bool) async throws -> Playable {
        let series = try Self.decode(SeriesPage.self, from: try await Self.fetch(station.url))
        guard let show = Self.pick(series.appData.shows.items, fromStart: fromStart, isFinished: PlaybackMemory.isFinished) else {
            throw series.appData.shows.items.isEmpty ? AdapterError.nothingToPlay(Self.source) : AdapterError.allHeard
        }
        guard let showURL = URL(string: show.itemUrl, relativeTo: Self.base)?.absoluteURL else {
            throw AdapterError.pageFormatChanged(Self.source)
        }
        let detail = try Self.decode(ShowPage.self, from: try await Self.fetch(showURL))
        let playable = try Self.playable(detail.appData.show, page: showURL)
        Self.log.info("show \(playable.id ?? "-", privacy: .public) \(playable.title ?? "-", privacy: .public), \(playable.timeline.count) tracks")
        return playable
    }

    /// The series page. While a show plays, the player opens the show page instead.
    func website(for station: Station) async -> URL? { station.website ?? station.url }

    /// The stream of a show carries no ICY titles. The timeline gives the tracks.
    func nowPlaying(for signal: Signal, on station: Station) -> NowPlaying? { nil }

    /// The radio page lists the series: https://bandcamp.com/radio.
    func lists(_ source: URL) -> Bool {
        guard let host = source.host()?.lowercased(), host == "bandcamp.com" || host == "www.bandcamp.com" else { return false }
        return source.pathComponents.filter { $0 != "/" } == ["radio"]
    }

    /// The series of the radio page, as channels. `exclude` takes series slugs.
    func channels(in source: URL, exclude: [String]) async throws -> [Station] {
        let page = try Self.decode(RadioPage.self, from: try await Self.fetch(source))
        return Self.channels(page.appData.radioFranchiseNavItems, exclude: exclude)
    }

    static func channels(_ items: [RadioPage.Series], exclude: [String]) -> [Station] {
        items.filter { !exclude.contains($0.slug) }.compactMap { series in
            URL(string: "https://bandcamp.com/radio/\(series.slug)").map { Station(name: series.title, url: $0) }
        }
    }

    // MARK: Parsing, without network

    /// The series slug of a channel URL, or nil when the URL is not a series page.
    static func series(of url: URL) -> String? {
        guard let host = url.host()?.lowercased(), host == "bandcamp.com" || host == "www.bandcamp.com" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2, parts[0] == "radio", !parts[1].isEmpty else { return nil }
        return parts[1]
    }

    /// The id under which PlaybackMemory keeps a show.
    static func id(of itemId: Int) -> String { "bandcamp:\(itemId)" }

    /// The newest show that is not finished. Nil when all are finished: the channel
    /// then stops with "all heard" (design note D8), it does not loop.
    /// The newest unfinished show; from the start, the newest show.
    static func pick(_ items: [SeriesPage.Item], fromStart: Bool = false, isFinished: (String) -> Bool) -> SeriesPage.Item? {
        fromStart ? items.first : items.first { !isFinished(id(of: $0.itemId)) }
    }

    static func playable(_ show: ShowPage.Show, page: URL) throws -> Playable {
        guard let stream = URL(string: show.compiledTrack.streamUrl), show.compiledTrack.duration > 0 else {
            throw AdapterError.pageFormatChanged(source)
        }
        let timeline = show.tracks.compactMap { track -> Segment? in
            guard let start = track.timecode, let title = track.title else { return nil }
            return Segment(start: start, value: NowPlaying(
                kind: .track, text: title, artist: track.artistName,
                artwork: track.artId.flatMap(artwork), link: track.url.flatMap { URL(string: $0) }))
        }.sorted { $0.start < $1.start }
        let contents = timeline.map { segment in
            ContentItem(id: "position:\(Int(segment.start))", title: segment.value.text,
                        artist: segment.value.artist, target: .position(segment.start))
        }
        return Playable(
            url: stream, mode: .onDemand(duration: show.compiledTrack.duration),
            id: id(of: show.itemId), title: title(of: show), page: page, timeline: timeline,
            contents: contents)
    }

    /// "Rosetta, 4 Dec 2026" from the title and a date like "04 Dec 2026 00:00:00 GMT".
    static func title(of show: ShowPage.Show) -> String? {
        let day = show.date.map { date in
            date.split(separator: " ").prefix(3)
                .enumerated().map { $0.offset == 0 && $0.element.hasPrefix("0") ? String($0.element.dropFirst()) : String($0.element) }
                .joined(separator: " ")
        }
        return [show.title, day].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ").nilIfEmpty
    }

    static func artwork(_ artId: Int) -> URL? {
        URL(string: "https://f4.bcbits.com/img/a\(artId)_10.jpg")
    }

    /// The JSON in the page's data-blob attribute, with the HTML entities decoded.
    static func blob(in html: String) throws -> Data {
        try attribute("data-blob", in: html)
    }

    /// The value of the first HTML attribute with this name, with the entities decoded.
    static func attribute(_ name: String, in html: String, source: String = source) throws -> Data {
        guard let start = html.range(of: "\(name)=\""),
              let end = html[start.upperBound...].firstIndex(of: "\"")
        else { throw AdapterError.pageFormatChanged(source) }
        return Data(unescape(html[start.upperBound..<end]).utf8)
    }

    static func decode<T: Decodable>(_ type: T.Type, from html: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: try blob(in: html))
        } catch let error as AdapterError {
            throw error
        } catch {
            log.error("cannot decode \(String(describing: type), privacy: .public): \(error, privacy: .public)")
            throw AdapterError.pageFormatChanged(source)
        }
    }

    /// Decodes &quot; &amp; &lt; &gt; &apos; and numeric entities such as &#39; or &#x27;.
    static func unescape(_ text: Substring) -> String {
        var out = ""
        var rest = text[...]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            guard let semi = rest[amp...].firstIndex(of: ";"), rest.distance(from: amp, to: semi) <= 10 else {
                out += "&"
                rest = rest[rest.index(after: amp)...]
                continue
            }
            let name = rest[rest.index(after: amp)..<semi]
            if let char = entity(name) {
                out.append(char)
            } else {
                out += rest[amp...semi]
            }
            rest = rest[rest.index(after: semi)...]
        }
        return out + rest
    }

    private static func entity(_ name: Substring) -> Character? {
        switch name {
        case "quot": return "\""
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "apos": return "'"
        default:
            guard name.hasPrefix("#") else { return nil }
            let digits = name.dropFirst()
            let value = digits.hasPrefix("x") || digits.hasPrefix("X")
                ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            return value.flatMap(Unicode.Scalar.init).map(Character.init)
        }
    }

    // MARK: Network

    /// A Bandcamp page as text. Shared with the Daily adapter.
    static func fetch(_ url: URL, source: String = source) async throws -> String {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15))
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw AdapterError.http(source, http.statusCode)
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Page data, only the fields skala uses

    struct RadioPage: Decodable {
        let appData: AppData
        struct AppData: Decodable { let radioFranchiseNavItems: [Series] }
        struct Series: Decodable {
            let title: String
            let slug: String
        }
    }

    struct SeriesPage: Decodable {
        let appData: AppData
        struct AppData: Decodable { let shows: Shows }
        struct Shows: Decodable { let items: [Item] }
        struct Item: Decodable {
            let itemId: Int
            let itemUrl: String
        }
    }

    struct ShowPage: Decodable {
        let appData: AppData
        struct AppData: Decodable { let show: Show }
        struct Show: Decodable {
            let itemId: Int
            let title: String?
            let date: String?
            let compiledTrack: Compiled
            let tracks: [Track]
        }
        struct Compiled: Decodable {
            let streamUrl: String
            let duration: Double
        }
        struct Track: Decodable {
            let title: String?
            let artistName: String?
            let timecode: Double?
            let artId: Int?
            let url: String?
        }
    }
}

nonisolated private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
