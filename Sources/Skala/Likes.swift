import Foundation
import Observation

/// A like (L1–L3): a snapshot of what played, complete in itself, so the
/// Liked list needs nothing else, also years later. It is one line in the
/// month file of the history; an unlike is one more line. The snapshot
/// works for a track that skala never played, too, such as one from ARD's
/// list of recent tracks.
nonisolated struct Like: Codable, Equatable, Identifiable, Sendable {
    var type = "like"
    var id: UUID
    /// When Dirk liked it.
    var at: Date
    var channel: String
    var url: URL?
    var kind: String
    var artist: String?
    var title: String
    var album: String?
    var year: Int?
    var cover: URL?
    var link: URL?
    /// The catalogue that confirmed the track, for example "iTunes".
    var catalogue: String?
    /// The line as the station sent it, when artist and title are a reading of it.
    var source: String?
    /// The history item, when skala heard it.
    var heard: UUID?
    /// When it played, if known.
    var played: Date?
    /// An on-demand item: its page and the position where the item started, for replay (L4).
    var page: URL?
    var position: Double?

    /// One like per song, on any station: artist and title as the match rule
    /// normalises them. Without an artist: the title on its channel.
    var key: String { Self.key(artist: artist, title: title, channel: url) }

    static func key(artist: String?, title: String, channel: URL?) -> String {
        if let artist { return "track|" + Match.artist(artist) + "|" + Match.title(title) }
        return "item|" + (channel?.absoluteString ?? "") + "|" + Match.title(title)
    }

    /// The value for the displays and the track card.
    var value: NowPlaying {
        NowPlaying(kind: NowPlaying.Kind(rawValue: kind) ?? .track, text: title, artist: artist, artwork: cover, link: link)
    }

    /// Where and when it played, for the track card.
    var origin: Played {
        Played(station: channel, start: played ?? at, stream: url, heard: heard, page: page, position: position)
    }
}

/// Takes a like back. The like line stays; this line cancels it.
nonisolated struct Unlike: Codable, Equatable, Sendable {
    var type = "unlike"
    /// The like.
    var id: UUID
    var at: Date
}

/// The likes: read from the history files at launch, then kept up to date.
/// A song counts as liked on every station: exactly by its key, or as a near
/// match by the score of the cover matching (Match, A8), so a station's typo
/// does not hide a like.
@Observable final class Likes {
    /// Newest first.
    private(set) var items: [Like] = [] {
        didSet { reindex() }
    }
    /// The keys of all likes, for the exact check without a search.
    @ObservationIgnored private var keys: Set<String> = []
    /// Near matches found before, by key; cleared when the likes change.
    @ObservationIgnored private var near: [String: [UUID]] = [:]
    @ObservationIgnored private let logbook: Logbook?
    @ObservationIgnored private let now: () -> Date

    init(logbook: Logbook?, now: @escaping () -> Date = Date.init) {
        self.logbook = logbook
        self.now = now
        load()
    }

    /// Artist and title of a value for a like: as a catalogue confirmed them,
    /// else as the guess reads a line "Artist - Title" (A6). So a liked song
    /// is found on a station that sends only such a line, also in cover-free mode.
    static func reading(of value: NowPlaying, info: InfoStore) -> (artist: String?, title: String, shown: NowPlaying) {
        let shown = info.confirmed(value) ?? value
        if shown.artist == nil, let guess = value.guess { return (guess.artist, guess.title, shown) }
        return (shown.artist, shown.text, shown)
    }

    /// The key of a value, from the same reading as its snapshot.
    static func key(of value: NowPlaying, played: Played, info: InfoStore) -> String {
        let reading = reading(of: value, info: info)
        return Like.key(artist: reading.artist, title: reading.title, channel: played.stream)
    }

    /// The likes of this song: the same key, else a near match of artist and
    /// title at or above the match threshold. A show or headline matches only exactly.
    func likes(of value: NowPlaying?, played: Played, info: InfoStore) -> [Like] {
        guard let value else { return [] }
        let key = Self.key(of: value, played: played, info: info)
        if keys.contains(key) { return items.filter { $0.key == key } }
        let reading = Self.reading(of: value, info: info)
        guard let artist = reading.artist else { return [] }
        let ids = near[key] ?? {
            let found = items.filter { like in
                guard let other = like.artist else { return false }
                let score = min(Match.similarity(Match.artist(other), Match.artist(artist)),
                                Match.similarity(Match.title(like.title), Match.title(reading.title)))
                return score >= Preferences.matchThreshold
            }.map(\.id)
            near[key] = found
            return found
        }()
        return items.filter { ids.contains($0.id) }
    }

    func isLiked(_ value: NowPlaying?, played: Played, info: InfoStore) -> Bool {
        !likes(of: value, played: played, info: info).isEmpty
    }

    /// Likes the value, or takes back every like of this song, also one made
    /// on another station or as a near match.
    func toggle(_ value: NowPlaying?, played: Played, info: InfoStore) {
        guard let value else { return }
        let found = likes(of: value, played: played, info: info)
        if !found.isEmpty {
            unlike(found)
        } else if let like = Self.snapshot(of: value, played: played, info: info, at: now()) {
            items.insert(like, at: 0)
            logbook?.write(like, month: like.at)
        }
    }

    func unlike(_ taken: [Like]) {
        let ids = Set(taken.map(\.id))
        for id in ids {
            logbook?.write(Unlike(id: id, at: now()), month: now())
        }
        items.removeAll { ids.contains($0.id) }
    }

    private func reindex() {
        keys = Set(items.map(\.key))
        near = [:]
    }

    /// What a like keeps: the value as a catalogue confirmed it, with album,
    /// year, cover and link, and where and when it played.
    static func snapshot(of value: NowPlaying, played: Played, info: InfoStore, at: Date) -> Like? {
        let reading = reading(of: value, info: info)
        guard !reading.title.isEmpty else { return nil }
        let recording = info.recording(of: value)
        let line = reading.artist.map { "\($0) – \(reading.title)" } ?? reading.title
        return Like(id: UUID(), at: at, channel: played.station, url: played.stream, kind: reading.shown.kind.rawValue,
                    artist: reading.artist, title: reading.title, album: recording?.album, year: recording?.year,
                    cover: reading.shown.artwork ?? recording?.artwork, link: value.link ?? recording?.link,
                    catalogue: recording?.catalogue, source: line == value.line ? nil : value.text,
                    heard: played.heard, played: played.start, page: played.page, position: played.position)
    }

    private func load() {
        guard let logbook else { return }
        var likes: [Like] = []
        var taken = Set<UUID>()
        for line in logbook.lines(ofTypes: ["like", "unlike"]) {
            if let like = logbook.decode(line, as: Like.self, type: "like") {
                likes.append(like)
            } else if let unlike = logbook.decode(line, as: Unlike.self, type: "unlike") {
                taken.insert(unlike.id)
            }
        }
        items = likes.filter { !taken.contains($0.id) }.sorted { $0.at > $1.at }
    }
}
