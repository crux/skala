import AppKit
import Observation

/// The channels of the dynamic groups, for example the Bandcamp Radio series
/// or the Daily articles of the feed.
///
/// A requester on the display side of the augmentation: it posts needs for the
/// sources of the station file, and the InfoStore holds what the providers
/// find. A list stays fresh for an hour (Key.maxAge). The needs are posted
/// again at each station file change, after the Mac wakes, and once an hour,
/// so a stale list is fetched again. A failed refresh keeps the last list.
@Observable
final class ChannelLists {
    private(set) var sources: [Source] = []
    @ObservationIgnored private let info: InfoStore
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeToken: (any NSObjectProtocol)?

    /// The channels per source URL, as far as the store knows them.
    var lists: [URL: [Station]] {
        Dictionary(sources.compactMap { source in
            info.channels(source.url, exclude: source.exclude).map { (source.url, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Why a source could not be listed, per source URL.
    var problems: [URL: String] {
        Dictionary(sources.compactMap { source in
            info.problems[Self.key(source)].map { (source.url, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }

    /// All listed channels, for "Play" without a current station.
    var allStations: [Station] { sources.flatMap { info.channels($0.url, exclude: $0.exclude) ?? [] } }

    init(info: InfoStore) {
        self.info = info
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

    /// Takes the sources of the station file and asks for their lists.
    func update(_ sources: [Source]) {
        self.sources = sources
        refresh()
    }

    func refresh() {
        for source in sources {
            info.need(Self.key(source), priority: .prefetch)
        }
    }

    private static func key(_ source: Source) -> Key {
        .channels(source: source.url, exclude: source.exclude)
    }
}
