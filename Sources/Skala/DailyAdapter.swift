import Foundation
import os

/// Bandcamp Daily: a section such as https://daily.bandcamp.com/best-electronic
/// (a monthly genre column), or a single article, is a channel (build step 2b).
///
/// Each article embeds one player per album. The page carries these players
/// as JSON in its `data-player-infos` attribute. The channel is a sampler
/// (D7): one track per album, the editors' pick, in article order.
///
/// For a section, resolve reads the section page again at each start, so new
/// articles come in by themselves. It plays the newest article that has
/// unheard tracks. A finished track counts as heard everywhere, also in other
/// channels. When nothing unheard is left, the channel stops with "all heard" (D8).
nonisolated struct DailyAdapter: Adapter {
    private static let log = Logger(subsystem: Log.subsystem, category: "daily")
    private static let host = "daily.bandcamp.com"
    private static let source = "Bandcamp Daily"
    /// How many articles of a section resolve looks at before it gives up.
    private static let maxArticles = 30

    enum Form: Equatable {
        case section(String)
        case article(section: String, slug: String)
    }

    func matches(_ url: URL) -> Bool { Self.form(of: url) != nil }

    func resolve(_ station: Station) async throws -> Playable {
        try await resolve(station, preferred: nil)
    }

    /// The chosen album, if the channel still holds it. Otherwise the normal pick.
    func resolve(_ station: Station, preferring item: String) async throws -> Playable {
        do {
            return try await resolve(station, preferred: item)
        } catch AdapterError.allHeard, AdapterError.nothingToPlay {
            return try await resolve(station, preferred: nil)
        }
    }

    func resolveFromStart(_ station: Station) async throws -> Playable {
        try await resolve(station, preferred: nil, fromStart: true)
    }

    private func resolve(_ station: Station, preferred: String?, fromStart: Bool = false) async throws -> Playable {
        guard let form = Self.form(of: station.url) else { throw AdapterError.nothingToPlay(Self.source) }
        let articles: [URL]
        switch form {
        case .article:
            articles = [station.url]
        case .section(let name):
            articles = Self.articleLinks(in: try await BandcampAdapter.fetch(station.url, source: Self.source), section: name)
            guard !articles.isEmpty else { throw AdapterError.pageFormatChanged(Self.source) }
        }
        var anyMusic = false
        for article in articles.prefix(Self.maxArticles) {
            let html = try await BandcampAdapter.fetch(article, source: Self.source)
            let entries = try Self.entries(in: html)
            anyMusic = anyMusic || !entries.isEmpty
            if let entry = Self.pick(entries, preferring: preferred, fromStart: fromStart, isFinished: PlaybackMemory.isFinished) {
                let playable = try Self.playable(entry, of: entries, article: article, title: Self.title(in: html))
                Self.log.info("\(playable.id ?? "-", privacy: .public) \(playable.title ?? "-", privacy: .public)")
                return playable
            }
        }
        // An article without players, such as an announcement, has nothing to play.
        throw anyMusic ? AdapterError.allHeard : AdapterError.nothingToPlay(Self.source)
    }

    /// The section page. While a track plays, the player opens its article instead.
    func website(for station: Station) async -> URL? { station.website ?? station.url }

    /// The tracks carry no ICY titles. The timeline gives the track.
    func nowPlaying(for signal: Signal, on station: Station) -> NowPlaying? { nil }

    /// Daily itself is a source: its RSS feed lists the newest articles (D10).
    func lists(_ source: URL) -> Bool {
        source.host()?.lowercased() == Self.host && source.pathComponents.filter { $0 != "/" }.isEmpty
    }

    /// The articles of the feed as channels, newest first. Each one is an
    /// article channel. `exclude` takes section names such as "album-of-the-day".
    func channels(in source: URL, exclude: [String]) async throws -> [Station] {
        guard let feed = URL(string: "https://\(Self.host)/feed") else { return [] }
        let channels = Self.feedChannels(in: try await BandcampAdapter.fetch(feed, source: Self.source), exclude: exclude)
        guard !channels.isEmpty else { throw AdapterError.pageFormatChanged(Self.source) }
        return channels
    }

    /// The items of the RSS feed: title and link, only articles of daily.bandcamp.com,
    /// without the excluded sections. Radio episodes are not Daily articles.
    static func feedChannels(in xml: String, exclude: [String]) -> [Station] {
        xml.matches(of: /<item>(.*?)<\/item>/.dotMatchesNewlines()).compactMap { match -> Station? in
            let item = match.output.1
            guard let rawTitle = item.firstMatch(of: /<title>(.*?)<\/title>/.dotMatchesNewlines())?.output.1,
                  let rawLink = item.firstMatch(of: /<link>(.*?)<\/link>/.dotMatchesNewlines())?.output.1,
                  let url = URL(string: rawLink.trimmingCharacters(in: .whitespacesAndNewlines)),
                  case .article(let section, _)? = form(of: url),
                  !exclude.contains(section)
            else { return nil }
            let title = BandcampAdapter.unescape(rawTitle
                .replacing("<![CDATA[", with: "").replacing("]]>", with: "")[...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? nil : Station(name: title, url: url)
        }
    }

    // MARK: Parsing, without network

    static func form(of url: URL) -> Form? {
        guard url.host()?.lowercased() == host else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.allSatisfy(isSlug) else { return nil }
        switch parts.count {
        case 1: return .section(parts[0])
        case 2: return .article(section: parts[0], slug: parts[1])
        default: return nil
        }
    }

    /// The id under which PlaybackMemory keeps a track. The same track in two
    /// articles counts as heard once.
    static func id(of trackId: Int) -> String { "bandcamp-track:\(trackId)" }

    /// The article links of a section page, in page order (newest first), without repeats.
    static func articleLinks(in html: String, section: String) -> [URL] {
        guard isSlug(section),
              let pattern = try? Regex(#"href="(?:https://daily\.bandcamp\.com)?/"# + section + #"/([a-z0-9-]+)""#)
        else { return [] }
        var seen = Set<String>()
        return html.matches(of: pattern).compactMap { match -> URL? in
            guard let slug = match.output[1].substring.map(String.init), seen.insert(slug).inserted else { return nil }
            return URL(string: "https://\(host)/\(section)/\(slug)")
        }
    }

    /// One album of an article with the track that the sampler plays.
    struct AlbumPick {
        let index: Int
        let count: Int
        let album: PlayerInfo
        let track: PlayerInfo.Track
    }

    /// The sampler entries of an article: per album the editors' pick, or the
    /// first streamable track. Albums that do not stream are left out. An article
    /// without players has no entries; only unreadable player data is a format change.
    static func entries(in html: String) throws -> [AlbumPick] {
        guard html.contains("data-player-infos=\"") else { return [] }
        let players: [PlayerInfo]
        do {
            players = try JSONDecoder().decode([PlayerInfo].self,
                                               from: try BandcampAdapter.attribute("data-player-infos", in: html, source: source))
        } catch let error as AdapterError {
            throw error
        } catch {
            log.error("cannot decode the players: \(error, privacy: .public)")
            throw AdapterError.pageFormatChanged(source)
        }
        return players.enumerated().compactMap { offset, album in
            let playable = (album.tracklist ?? []).filter { $0.streaming == 1 && $0.mp3 != nil }
            let pick = playable.first { $0.trackNumber != nil && $0.trackNumber == album.featuredTrackNumber } ?? playable.first
            return pick.map { AlbumPick(index: offset + 1, count: players.count, album: album, track: $0) }
        }
    }

    /// With a preferred item: that item, if this article holds it, heard or not.
    /// From the start: the first entry, heard or not. Otherwise the first unheard
    /// entry in article order.
    static func pick(_ entries: [AlbumPick], preferring preferred: String?, fromStart: Bool = false,
                     isFinished: (String) -> Bool) -> AlbumPick? {
        if let preferred { return entries.first { id(of: $0.track.trackId) == preferred } }
        if fromStart { return entries.first }
        return entries.first { !isFinished(id(of: $0.track.trackId)) }
    }

    static func playable(_ entry: AlbumPick, of entries: [AlbumPick], article: URL, title: String?) throws -> Playable {
        guard let stream = entry.track.mp3, let duration = entry.track.duration, duration > 0 else {
            throw AdapterError.pageFormatChanged(source)
        }
        let value = NowPlaying(
            kind: .track, text: entry.track.title ?? entry.album.title ?? "",
            artist: entry.track.artist,
            artwork: (entry.track.artId ?? entry.album.artId).flatMap(BandcampAdapter.artwork),
            link: entry.album.albumURL.flatMap { URL(string: $0) })
        let position = "Album \(entry.index) of \(entry.count)"
        let contents = entries.map { other in
            ContentItem(id: id(of: other.track.trackId),
                        title: other.album.title ?? other.track.title ?? "Album \(other.index)",
                        artist: other.track.artist, target: .item(id(of: other.track.trackId)))
        }
        return Playable(
            url: stream, mode: .onDemand(duration: duration), id: id(of: entry.track.trackId),
            title: title.map { "\(compact($0)) · \(position)" } ?? position,
            page: article, timeline: [Segment(start: 0, value: value)], contents: contents)
    }

    /// The article title from the page's title tag, without " | Bandcamp Daily".
    static func title(in html: String) -> String? {
        guard let start = html.range(of: "<title>"), let end = html[start.upperBound...].range(of: "</title>") else { return nil }
        let raw = BandcampAdapter.unescape(html[start.upperBound..<end.lowerBound])
            .replacingOccurrences(of: "| Bandcamp Daily", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : raw
    }

    /// "November 2026" from "The Best Hip-Hop on Bandcamp, November 2026": the
    /// station name already says the genre. Other titles stay whole.
    static func compact(_ title: String) -> String {
        guard let match = title.firstMatch(of: /[,:]\s*([A-Z][a-z]+ \d{4})$/) else { return title }
        return String(match.output.1)
    }

    private static func isSlug(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }

    // MARK: Page data, only the fields skala uses

    struct PlayerInfo: Decodable {
        let title: String?
        let albumURL: String?
        let artId: Int?
        let featuredTrackNumber: Int?
        let tracklist: [Track]?

        enum CodingKeys: String, CodingKey {
            case title, tracklist
            case albumURL = "tralbum_url"
            case artId = "art_id"
            case featuredTrackNumber = "featured_track_number"
        }

        struct Track: Decodable {
            let trackId: Int
            let title: String?
            let artist: String?
            let trackNumber: Int?
            let artId: Int?
            let streaming: Int?
            let duration: Double?
            let audio: [String: String]?

            var mp3: URL? { audio?["mp3-128"].flatMap { URL(string: $0) } }

            enum CodingKeys: String, CodingKey {
                case artist, streaming
                case trackId = "track_id"
                case title = "track_title"
                case trackNumber = "track_number"
                case artId = "art_id"
                case duration = "audio_track_duration"
                case audio = "audio_url"
            }
        }
    }
}
