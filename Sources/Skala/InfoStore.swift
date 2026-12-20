import AppKit
import Observation
import os

/// The store of facts (design note, "Augmentation"). Displays read facts from
/// it and post needs for what is missing or stale. A new fact is the event:
/// the store is observable, so a display that reads a fact improves when it
/// arrives. Stable facts also go to the disk cache in ~/.cache/skala (A2).
@Observable
final class InfoStore {
    private(set) var facts: [Key: Fact] = [:]
    /// Why the last attempt for a key failed. A later success clears it.
    private(set) var problems: [Key: String] = [:]

    @ObservationIgnored let queue: WorkQueue
    /// The clock, replaceable in tests.
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored private var fetchedAt: [Key: Date] = [:]
    /// The provider's own expiry per key, for example the end of a track.
    @ObservationIgnored private var expiry: [Key: Date] = [:]
    /// Live needs: asked again whenever their fact expires, until unwatched.
    @ObservationIgnored private var watched: [Key: Priority] = [:]
    @ObservationIgnored private var renewals: [Key: Task<Void, Never>] = [:]
    @ObservationIgnored private var decoded: [URL: NSImage] = [:]
    @ObservationIgnored private let disk: DiskCache?
    private let log = Logger(subsystem: Log.subsystem, category: "info")

    /// ~/.cache/skala, after the XDG convention like ~/.config/skala (A2).
    static let defaultCache = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cache/skala")

    init(cacheDirectory: URL? = InfoStore.defaultCache, providers: [any Provider] = Providers.all,
         maxPerHost: Int = 2, maxRunning: Int = 6) {
        disk = cacheDirectory.map { DiskCache(directory: $0) }
        queue = WorkQueue(providers: providers, maxPerHost: maxPerHost, maxRunning: maxRunning)
        queue.store = self
        loadDisk()
    }

    // MARK: The display side

    /// Asks for a fact. Nothing happens when a fresh one exists. An owner lets
    /// a display withdraw the need, for example when its row scrolls out of view.
    func need(_ key: Key, priority: Priority = .visible, owner: UUID? = nil) {
        // A need that no provider takes is no error: cover lookups can be off.
        guard !isFresh(key), queue.canProvide(key) else { return }
        queue.submit(key, priority: priority, owner: owner)
    }

    /// Withdraws a need. A need that nobody holds any more leaves the queue (A3).
    func release(_ key: Key, owner: UUID) {
        queue.release(key, owner: owner)
    }

    /// A live need, for example what plays on the current station. The store
    /// asks again whenever the fact expires, at the time the provider set,
    /// until the display unwatches it.
    func watch(_ key: Key, priority: Priority = .playing) {
        watched[key] = priority
        need(key, priority: priority)
        scheduleRenewal(key)
    }

    func unwatch(_ key: Key) {
        watched[key] = nil
        renewals.removeValue(forKey: key)?.cancel()
    }

    /// True when some provider can fill the need at all.
    func canProvide(_ key: Key) -> Bool {
        queue.canProvide(key)
    }

    /// What plays now on a live station, as a provider reported it.
    func nowPlaying(_ stream: URL) -> NowPlaying? {
        guard case .nowPlaying(let value, _)? = facts[.nowPlaying(stream)] else { return nil }
        return value
    }

    /// The recording a catalogue found for a track without a cover of its own,
    /// when its score reaches the threshold of now (Preferences.matchThreshold).
    /// In cover-free mode none: also a cached cover would load from a catalogue's server.
    func recording(of value: NowPlaying?) -> Recording? {
        guard Preferences.lookUpCovers, let key = Key.recording(of: value),
              case .recording(let recording?, _)? = facts[key],
              recording.match >= Preferences.matchThreshold else { return nil }
        return recording
    }

    /// A title line read as "Artist - Title" becomes a track with cover when a
    /// catalogue knows the recording; else it stays as the station sent it (A6).
    func confirmed(_ value: NowPlaying?) -> NowPlaying? {
        guard let value, let guess = value.guess, let recording = recording(of: value) else { return value }
        return NowPlaying(kind: .track, text: guess.title, artist: guess.artist, artwork: recording.artwork, start: value.start)
    }

    /// "Not this track" (T3): the match is wrong, says the listener. Skala
    /// forgets it for good and shows no cover rather than this one; a later
    /// lookup does not bring it back. Deleting the cache undoes it.
    func reject(_ value: NowPlaying?) {
        guard let key = Key.recording(of: value) else { return }
        put(key, .recording(nil, until: .distantFuture))
    }

    /// The cover of a value: its own, else the one a catalogue found.
    func cover(of value: NowPlaying?) -> URL? {
        value?.artwork ?? recording(of: value)?.artwork
    }

    func recentTracks(_ stream: URL) -> [NowPlaying]? {
        guard case .tracks(let tracks)? = facts[.recentTracks(stream)] else { return nil }
        return tracks
    }

    func image(_ url: URL?) -> NSImage? {
        guard let url, case .image(let data)? = facts[.image(url)] else { return nil }
        if let image = decoded[url] { return image }
        let image = NSImage(data: data)
        decoded[url] = image
        return image
    }

    /// The website of a station, or nil while unknown or when it names none.
    func website(_ stream: URL) -> URL? {
        guard case .website(let url)? = facts[.website(stream)] else { return nil }
        return url
    }

    func channels(_ source: URL, exclude: [String]) -> [Station]? {
        guard case .channels(let channels)? = facts[.channels(source: source, exclude: exclude)] else { return nil }
        return channels
    }

    func isFresh(_ key: Key) -> Bool {
        guard let due = staleAt(key) else { return fetchedAt[key] != nil }
        return now() < due
    }

    /// When the fact for a key turns stale: the provider's expiry, else its age limit.
    private func staleAt(_ key: Key) -> Date? {
        if let until = expiry[key] { return until }
        guard let at = fetchedAt[key], let maxAge = key.maxAge else { return nil }
        return at.addingTimeInterval(maxAge)
    }

    /// Asks again for a watched key when its fact turns stale.
    private func scheduleRenewal(_ key: Key, after fallback: TimeInterval? = nil) {
        guard watched[key] != nil else { return }
        renewals[key]?.cancel()
        let due = fallback.map { now().addingTimeInterval($0) } ?? staleAt(key)
        guard let due else { return }
        let delay = max(1, due.timeIntervalSince(now()))
        renewals[key] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, let priority = self.watched[key] else { return }
            self.need(key, priority: priority)
        }
    }

    // MARK: The receiving side

    func put(_ key: Key, _ fact: Fact) {
        switch fact {
        case .image(let data): log.debug("image \(data.count) bytes for \(String(describing: key), privacy: .public)")
        case .website(let url): log.info("website \(url?.absoluteString ?? "none", privacy: .public) for \(String(describing: key), privacy: .public)")
        case .channels(let list): log.info("\(list.count) channels for \(String(describing: key), privacy: .public)")
        case .nowPlaying(let value, let until): log.info("now \(value.line, privacy: .public) until \(until, privacy: .public)")
        case .tracks(let tracks): log.info("\(tracks.count) recent tracks for \(String(describing: key), privacy: .public)")
        case .recording(let found, let until):
            let text = found.map {
                "\($0.catalogue): \($0.artist) – \($0.title) on \($0.album ?? "?"), match \(String(format: "%.2f", $0.match))"
            } ?? (until == nil ? "no catalogue knows it"
                  : until == .distantFuture ? "not this track, says the listener"
                  : "no match, a catalogue was busy; again after a day")
            log.info("\(text, privacy: .public) for \(String(describing: key), privacy: .public)")
        }
        facts[key] = fact
        fetchedAt[key] = now()
        expiry[key] = fact.expiry
        problems[key] = nil
        scheduleRenewal(key)
        if case .image(let url) = key { decoded[url] = nil }
        if key.persists { saveDisk() }
    }

    func fail(_ key: Key, _ message: String) {
        problems[key] = message
        // A watched need keeps trying, calmly, after the queue's own retries.
        scheduleRenewal(key, after: 60)
        log.error("\(String(describing: key), privacy: .public): \(message, privacy: .public)")
    }

    // MARK: Disk cache

    private func loadDisk() {
        guard let disk else { return }
        for entry in disk.load() where entry.key.persists {
            facts[entry.key] = switch entry.fact {
            case .website(let url): .website(url)
            case .recording(let recording): .recording(recording, until: entry.expiry)
            }
            fetchedAt[entry.key] = entry.fetchedAt
            expiry[entry.key] = entry.expiry
        }
    }

    private func saveDisk() {
        guard let disk else { return }
        let entries = facts.compactMap { key, fact -> DiskCache.Entry? in
            guard key.persists, let at = fetchedAt[key] else { return nil }
            let stable: DiskCache.Stable? = switch fact {
            case .website(let url): .website(url)
            case .recording(let recording, _): .recording(recording)
            default: nil
            }
            return stable.map { DiskCache.Entry(key: key, fact: $0, fetchedAt: at, expiry: expiry[key]) }
        }
        disk.save(entries)
    }
}

/// The disk part of the store: one JSON file in ~/.cache/skala. The folder is
/// marked as excluded from backups, because Time Machine does not skip ~/.cache.
/// A file in an older format reads as empty; Skala then finds its facts again.
nonisolated struct DiskCache: Sendable {
    /// One stable fact on disk.
    struct Entry: Codable, Equatable, Sendable {
        var key: Key
        var fact: Stable
        var fetchedAt: Date
        /// The provider's own expiry, for example a day for an unknown track
        /// while a catalogue was busy. Nil: the key's age limit.
        var expiry: Date? = nil
    }

    /// The kinds of facts that persist (A2).
    enum Stable: Codable, Equatable, Sendable {
        case website(URL?)
        case recording(Recording?)
    }

    let directory: URL
    var file: URL { directory.appending(path: "facts.json") }

    func load() -> [Entry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? Self.decoder.decode([Entry].self, from: data)) ?? []
    }

    func save(_ facts: [Entry]) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var folder = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try Self.encoder.encode(facts).write(to: file, options: .atomic)
        } catch {
            Logger(subsystem: Log.subsystem, category: "info").error("cannot write the cache: \(error, privacy: .public)")
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
