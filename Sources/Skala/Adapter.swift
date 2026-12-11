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

    /// The website of the channel, for Open Website. It runs next to the
    /// playback, so a slow lookup does not delay the start.
    func website(for station: Station) async -> URL?

    /// What a signal of the stream means. Nil keeps the current value on screen.
    func nowPlaying(for signal: Signal, on station: Station) -> NowPlaying?
}

nonisolated extension Adapter {
    func website(for station: Station) async -> URL? { station.website }
}

/// What the player plays.
nonisolated struct Playable: Sendable {
    enum Mode: Equatable, Sendable {
        case live
        case onDemand(duration: TimeInterval)
    }

    let url: URL
    let mode: Mode
}

/// What the player reports back to the adapter.
nonisolated enum Signal: Sendable {
    case icyTitle(String)
    case position(TimeInterval)
}

/// What the screens show: the menu status line, Copy Title and Control Center.
nonisolated struct NowPlaying: Equatable, Sendable {
    enum Kind: Sendable {
        case track
        case show
        case headline
    }

    var kind: Kind
    var text: String
    var artist: String? = nil
    var artwork: URL? = nil
    var link: URL? = nil

    /// One line for the menu and for Copy Title.
    var line: String {
        artist.map { "\($0) – \(text)" } ?? text
    }
}

nonisolated enum Adapters {
    /// Family adapters come first. The generic ICY adapter takes every other URL.
    static let all: [any Adapter] = [ICYAdapter()]

    static func adapter(for url: URL) -> any Adapter {
        all.first { $0.matches(url) } ?? ICYAdapter()
    }
}
