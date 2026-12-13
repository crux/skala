import AppKit
import Observation
import os

/// The channels of the dynamic groups, for example the Bandcamp Radio series
/// or the Daily articles of the feed. Each source's adapter lists them.
///
/// The lists refresh at launch, after the station file changes, after the Mac
/// wakes, and once an hour. A failed refresh keeps the last good list and
/// shows the problem in the menu only while no list exists yet.
@Observable
final class ChannelLists {
    /// The channels per source URL.
    private(set) var lists: [URL: [Station]] = [:]
    /// Why a source could not be listed, per source URL.
    private(set) var problems: [URL: String] = [:]

    @ObservationIgnored private var sources: [Source] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeToken: (any NSObjectProtocol)?
    private let log = Logger(subsystem: Log.subsystem, category: "lists")

    /// All listed channels, for "Play" without a current station.
    var allStations: [Station] { sources.flatMap { lists[$0.url] ?? [] } }

    init() {
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        wakeToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Takes the sources of the station file and refreshes their lists.
    func update(_ sources: [Source]) {
        self.sources = sources
        let urls = Set(sources.map(\.url))
        lists = lists.filter { urls.contains($0.key) }
        problems = problems.filter { urls.contains($0.key) }
        refresh()
    }

    func refresh() {
        for source in sources {
            guard let adapter = Adapters.lister(for: source.url) else {
                problems[source.url] = "no adapter lists \(source.url.host() ?? source.url.absoluteString)"
                continue
            }
            Task { [weak self] in
                do {
                    let channels = try await adapter.channels(in: source.url, exclude: source.exclude)
                    self?.lists[source.url] = channels
                    self?.problems[source.url] = nil
                    self?.log.info("\(source.url.absoluteString, privacy: .public): \(channels.count) channels")
                } catch {
                    self?.problems[source.url] = error.localizedDescription
                    self?.log.error("\(source.url.absoluteString, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }
}
