import Foundation

// Augmentation (design note, section "Augmentation", decisions A1–A3).
//
// The display side posts needs for what it lacks. A work queue hands them to
// providers, which take the time they need. What a provider finds comes back
// as a fact into the InfoStore, and the arrival of a fact is the event that the
// displays observe. Displays and providers know nothing of each other.

/// What a display can ask for: a subject together with one facet of it.
nonisolated enum Key: Hashable, Sendable, Codable {
    /// The image behind a URL, for example the album art of a track.
    case image(URL)
    /// The website of a station, by its stream URL.
    case website(URL)
    /// The channels of a dynamic group's source.
    case channels(source: URL, exclude: [String])
    /// What plays on a live station now, by its stream URL. A live need: while
    /// the station plays, the store asks again whenever the fact expires.
    case nowPlaying(URL)
    /// The tracks a live station played recently, newest first.
    case recentTracks(URL)
    /// A recording as the music catalogues know it, by artist and title: for a
    /// track whose source gives no cover of its own.
    case recording(artist: String, title: String)

    /// The catalogue need for a value: a track with an artist and without a
    /// cover, or a title line that may be "Artist - Title" (A6).
    static func recording(of value: NowPlaying?) -> Key? {
        guard let value, value.artwork == nil else { return nil }
        if value.kind == .track, let artist = value.artist { return .recording(artist: artist, title: value.text) }
        if let guess = value.guess { return .recording(artist: guess.artist, title: guess.title) }
        return nil
    }

    /// The host of the subject. A provider can name another host that it contacts.
    var host: String {
        switch self {
        case .image(let url), .website(let url), .channels(let url, _), .nowPlaying(let url), .recentTracks(let url):
            url.host()?.lowercased() ?? ""
        case .recording: ""
        }
    }

    /// How long a fact stays fresh. Nil: for the whole session.
    var maxAge: TimeInterval? {
        switch self {
        case .image: nil
        case .website: 30 * 24 * 3600
        case .channels: 3600
        // A fact about what plays usually brings its own expiry (Fact.expiry).
        case .nowPlaying: 30
        case .recentTracks: 60
        case .recording: 30 * 24 * 3600
        }
    }

    /// Stable facts go to the disk cache (A2); facts about what plays now stay
    /// in memory. A recording is stable: its album and cover do not change.
    /// Images stay in memory for now.
    var persists: Bool {
        switch self {
        case .website, .recording: true
        case .image, .channels, .nowPlaying, .recentTracks: false
        }
    }
}

/// What a provider found.
nonisolated enum Fact: Equatable, Sendable {
    case image(Data)
    /// Nil: the station names no website. That is a fact too, and it stops the asking.
    case website(URL?)
    case channels([Station])
    /// What plays now, valid until the given time (for music: the end of the track).
    case nowPlaying(NowPlaying, until: Date)
    case tracks([NowPlaying])
    /// The closest recording of the catalogues, with its score. Nil: no
    /// catalogue knows the track; that is a fact too, and it stops the asking.
    /// With a date: a catalogue was busy, so the fact holds until then only.
    case recording(Recording?, until: Date?)

    /// The provider's own expiry, before Key.maxAge.
    var expiry: Date? {
        switch self {
        case .nowPlaying(_, let until): until
        case .recording(_, let until): until
        default: nil
        }
    }
}

/// The order in which the queue works needs off (A3): what is visible first.
nonisolated enum Priority: Int, Comparable, Sendable {
    case visible = 0
    case playing = 1
    case prefetch = 2

    static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
}

/// A source of facts. It knows nothing about the displays.
nonisolated protocol Provider: Sendable {
    func provides(_ key: Key) -> Bool
    func fetch(_ key: Key) async throws -> Fact
    /// The host that the provider contacts for this key, for the limit per host (A3).
    func host(for key: Key) -> String
}

nonisolated extension Provider {
    func host(for key: Key) -> String { key.host }
}

nonisolated enum Providers {
    static let all: [any Provider] = [ImageProvider(), WebsiteProvider(), ChannelsProvider(), ARDProvider(), RecordingProvider()]
}

/// Loads image data from its URL.
nonisolated struct ImageProvider: Provider {
    func provides(_ key: Key) -> Bool {
        if case .image = key { true } else { false }
    }

    func fetch(_ key: Key) async throws -> Fact {
        guard case .image(let url) = key else { throw AdapterError.nothingToPlay("images") }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw AdapterError.http(url.host() ?? "image", http.statusCode)
        }
        return .image(data)
    }
}

/// The website of a station: the adapter's website job, for example the
/// icy-url header of a stream, or the page of a Bandcamp channel.
nonisolated struct WebsiteProvider: Provider {
    func provides(_ key: Key) -> Bool {
        if case .website = key { true } else { false }
    }

    func fetch(_ key: Key) async throws -> Fact {
        guard case .website(let url) = key else { throw AdapterError.nothingToPlay("website") }
        let station = Station(name: url.host() ?? url.absoluteString, url: url)
        return .website(await Adapters.adapter(for: url).website(for: station))
    }
}

/// The channels of a dynamic group: the adapter's job "list channels".
nonisolated struct ChannelsProvider: Provider {
    func provides(_ key: Key) -> Bool {
        if case .channels(let source, _) = key { Adapters.lister(for: source) != nil } else { false }
    }

    func fetch(_ key: Key) async throws -> Fact {
        guard case .channels(let source, let exclude) = key, let lister = Adapters.lister(for: source) else {
            throw AdapterError.nothingToPlay("channels")
        }
        return .channels(try await lister.channels(in: source, exclude: exclude))
    }
}
