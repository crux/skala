import Foundation

/// A source family. An adapter claims channel URLs, resolves a channel into a
/// playable stream, and says what the signals of the stream mean.
/// See the design note "Skala adapter design" (decisions D1–D6).
nonisolated protocol Adapter: Sendable {
    /// True when the adapter handles this channel URL.
    func matches(_ url: URL) -> Bool

    /// The stream to play. Skala calls it at each start and each retry,
    /// because some sources sign their stream URLs for a short time only.
    func resolve(_ station: Station) async throws -> Playable

    /// The stream of one item that the user chose in the window, for example an
    /// album of a Daily article, even if it is heard already (W3).
    func resolve(_ station: Station, preferring item: String) async throws -> Playable

    /// The first item of the channel, heard or not: the newest show of a series,
    /// the first album of the newest article. For "Play Again from the Start"
    /// after "all heard" (D8: skala never loops by itself, only on request).
    func resolveFromStart(_ station: Station) async throws -> Playable

    /// The website of the channel, for Open Website. It runs next to the
    /// playback, so a slow lookup does not delay the start.
    func website(for station: Station) async -> URL?

    /// What a signal of the stream means. Nil keeps the current value on screen.
    func nowPlaying(for signal: Signal, on station: Station) -> NowPlaying?

    /// True when the adapter can list the channels of this source, for a dynamic group.
    func lists(_ source: URL) -> Bool

    /// The channels of a source, in the source's order. Entries whose section
    /// is in `exclude` are left out, for example "album-of-the-day".
    func channels(in source: URL, exclude: [String]) async throws -> [Station]
}

nonisolated extension Adapter {
    func resolve(_ station: Station, preferring item: String) async throws -> Playable { try await resolve(station) }
    func resolveFromStart(_ station: Station) async throws -> Playable { try await resolve(station) }
    func website(for station: Station) async -> URL? { station.website }
    func lists(_ source: URL) -> Bool { false }
    func channels(in source: URL, exclude: [String]) async throws -> [Station] { [] }
}

/// What the player plays.
nonisolated struct Playable: Sendable {
    enum Mode: Equatable, Sendable {
        case live
        case onDemand(duration: TimeInterval)
    }

    let url: URL
    let mode: Mode
    /// Stable id of an on-demand item, for the remembered position. Nil for a live stream.
    var id: String? = nil
    /// The title of an on-demand show, for the menu.
    var title: String? = nil
    /// The page of an on-demand show. It replaces the channel's website while the show plays.
    var page: URL? = nil
    /// The tracks of an on-demand show by start time, sorted. Empty for a live stream.
    var timeline: [Segment] = []
    /// What the channel holds around this item, for the window (W3): the tracks
    /// of a show, or the albums of a Daily article. Empty for a live stream.
    var contents: [ContentItem] = []

    /// The track at a play position. Between two tracks the last one stays (D1: a track wins).
    func segment(at position: TimeInterval) -> Segment? {
        timeline.last { $0.start <= position }
    }

    /// The next track after a play position, for Skip (D9). Nil at the last track.
    func segment(after position: TimeInterval) -> Segment? {
        timeline.first { $0.start > position + 1 }
    }

    /// Where "previous" goes (D11): the start of the current track, or within
    /// its first 3 seconds the start of the track before.
    func restart(at position: TimeInterval) -> TimeInterval {
        guard let current = segment(at: position) else { return 0 }
        if position - current.start > 3 { return current.start }
        return timeline.last { $0.start < current.start }?.start ?? 0
    }

    /// True within the first 3 seconds of the first track. "Previous" then
    /// leaves this item for the one played before it.
    func isAtStart(_ position: TimeInterval) -> Bool {
        let first = timeline.first?.start ?? 0
        let onFirstTrack = segment(at: position).map { $0.start == first } ?? true
        return onFirstTrack && position - first <= 3
    }
}

/// One entry of an on-demand timeline.
nonisolated struct Segment: Equatable, Sendable {
    let start: TimeInterval
    let value: NowPlaying
}

/// One line of a channel's content in the window (W3): read-only, with heard
/// marks. A click jumps to it, within the item or to another item.
nonisolated struct ContentItem: Equatable, Identifiable, Sendable {
    enum Target: Equatable, Sendable {
        /// A play position within the current item, for a track of a show.
        case position(TimeInterval)
        /// Another item of the channel, for an album of a Daily article.
        case item(String)
    }

    let id: String
    let title: String
    let artist: String?
    let target: Target
}

/// What the player reports back to the adapter.
nonisolated enum Signal: Sendable {
    case icyTitle(String)
}

/// Errors an adapter shows in the menu. Skala retries after most of them;
/// "all heard" ends the channel instead (D8).
nonisolated enum AdapterError: LocalizedError, Equatable {
    case http(String, Int)
    case pageFormatChanged(String)
    case nothingToPlay(String)
    case allHeard

    /// True when a retry cannot help, so the channel stops.
    var endsChannel: Bool { self == .allHeard }

    var errorDescription: String? {
        switch self {
        case .http(let source, let code): "\(source): HTTP \(code)"
        case .pageFormatChanged(let source): "\(source): page format changed"
        case .nothingToPlay(let source): "\(source): nothing to play"
        case .allHeard: "all heard"
        }
    }
}

/// What the screens show: the menu status line, Copy Title and Control Center.
nonisolated struct NowPlaying: Equatable, Sendable {
    enum Kind: String, Sendable {
        case track
        case show
        case headline
    }

    var kind: Kind
    var text: String
    var artist: String? = nil
    var artwork: URL? = nil
    var link: URL? = nil
    /// When it started, for a list of recent tracks.
    var start: Date? = nil
    /// A plain title line read as artist and title. It becomes a track only
    /// when a music catalogue knows the recording (A6).
    var guess: Guess? = nil

    struct Guess: Equatable, Sendable {
        let artist: String
        let title: String
    }

    /// One line for the menu and for Copy Title.
    var line: String {
        artist.map { "\($0) – \(text)" } ?? text
    }
}

nonisolated enum Adapters {
    /// Family adapters come first. The generic ICY adapter takes every other URL.
    static let all: [any Adapter] = [BandcampAdapter(), DailyAdapter(), ICYAdapter()]

    static func adapter(for url: URL) -> any Adapter {
        all.first { $0.matches(url) } ?? ICYAdapter()
    }

    /// The adapter that lists the channels of a dynamic group's source, if any.
    static func lister(for source: URL) -> (any Adapter)? {
        all.first { $0.lists(source) }
    }
}
