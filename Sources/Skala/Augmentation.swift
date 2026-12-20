import Foundation

// Augmentation (design note, section "Augmentation", decisions A1–A3).
//
// The display side posts needs for what it lacks. A work queue hands them to
// providers, which take the time they need. What a provider finds comes back
// as a fact into the InfoStore, and the arrival of a fact is the event that the
// displays observe. Displays and providers know nothing of each other.

/// What a display can ask for: a subject together with one facet of it.
nonisolated enum Key: Hashable, Sendable {
    /// The image behind a URL, for example the album art of a track.
    case image(URL)
    /// The website of a station, by its stream URL.
    case website(URL)
    /// The channels of a dynamic group's source.
    case channels(source: URL, exclude: [String])

    /// The host that the providers contact, for the limit per host (A3).
    var host: String {
        switch self {
        case .image(let url), .website(let url), .channels(let url, _): url.host()?.lowercased() ?? ""
        }
    }

    /// How long a fact stays fresh. Nil: for the whole session.
    var maxAge: TimeInterval? {
        switch self {
        case .image: nil
        case .website: 30 * 24 * 3600
        case .channels: 3600
        }
    }

    /// Stable facts go to the disk cache (A2); facts about tracks stay in memory.
    /// Album art is track media, so images stay in memory for now.
    var persists: Bool {
        switch self {
        case .website: true
        case .image, .channels: false
        }
    }

    /// The name under which the disk cache keeps the fact.
    var diskName: String? {
        switch self {
        case .website(let url): "website \(url.absoluteString)"
        case .image, .channels: nil
        }
    }
}

/// What a provider found.
nonisolated enum Fact: Equatable, Sendable {
    case image(Data)
    /// Nil: the station names no website. That is a fact too, and it stops the asking.
    case website(URL?)
    case channels([Station])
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
}

nonisolated enum Providers {
    static let all: [any Provider] = [ImageProvider(), WebsiteProvider(), ChannelsProvider()]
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
