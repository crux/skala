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
        guard !isFresh(key) else { return }
        queue.submit(key, priority: priority, owner: owner)
    }

    /// Withdraws a need. A need that nobody holds any more leaves the queue (A3).
    func release(_ key: Key, owner: UUID) {
        queue.release(key, owner: owner)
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
        guard let at = fetchedAt[key] else { return false }
        guard let maxAge = key.maxAge else { return true }
        return now().timeIntervalSince(at) < maxAge
    }

    // MARK: The receiving side

    func put(_ key: Key, _ fact: Fact) {
        switch fact {
        case .image(let data): log.debug("image \(data.count) bytes for \(String(describing: key), privacy: .public)")
        case .website(let url): log.info("website \(url?.absoluteString ?? "none", privacy: .public) for \(String(describing: key), privacy: .public)")
        case .channels(let list): log.info("\(list.count) channels for \(String(describing: key), privacy: .public)")
        }
        facts[key] = fact
        fetchedAt[key] = now()
        problems[key] = nil
        if case .image(let url) = key { decoded[url] = nil }
        if key.persists { saveDisk() }
    }

    func fail(_ key: Key, _ message: String) {
        problems[key] = message
        log.error("\(String(describing: key), privacy: .public): \(message, privacy: .public)")
    }

    // MARK: Disk cache

    private func loadDisk() {
        guard let disk else { return }
        for (name, stored) in disk.load() {
            guard name.hasPrefix("website "), let stream = URL(string: String(name.dropFirst("website ".count))) else { continue }
            facts[.website(stream)] = .website(stored.value.flatMap { URL(string: $0) })
            fetchedAt[.website(stream)] = stored.fetchedAt
        }
    }

    private func saveDisk() {
        guard let disk else { return }
        var stored: [String: DiskCache.Stored] = [:]
        for (key, fact) in facts {
            guard let name = key.diskName, let at = fetchedAt[key], case .website(let url) = fact else { continue }
            stored[name] = DiskCache.Stored(value: url?.absoluteString, fetchedAt: at)
        }
        disk.save(stored)
    }
}

/// The disk part of the store: one JSON file in ~/.cache/skala. The folder is
/// marked as excluded from backups, because Time Machine does not skip ~/.cache.
nonisolated struct DiskCache: Sendable {
    struct Stored: Codable, Equatable, Sendable {
        var value: String?
        var fetchedAt: Date
    }

    let directory: URL
    var file: URL { directory.appending(path: "facts.json") }

    func load() -> [String: Stored] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? Self.decoder.decode([String: Stored].self, from: data)) ?? [:]
    }

    func save(_ facts: [String: Stored]) {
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
