import AVFoundation
import AppKit
import Observation
import os

/// Plays one station at a time, through the adapter that claims its URL.
/// Reconnects when the stream drops and restarts the stream after the Mac
/// wakes from sleep.
@Observable
final class Player {
    enum State: Equatable, Sendable {
        case stopped
        case connecting
        case playing
        case retrying(String)
    }

    private(set) var station: Station?
    /// What the adapter made of the stream's signals.
    private(set) var nowPlaying: NowPlaying?
    /// The channel's website, for Open Website. Nil until the adapter found one.
    private(set) var website: URL?
    private(set) var state: State = .stopped

    var isActive: Bool { state != .stopped }
    /// One line for the menu and for Copy Title.
    var title: String? { nowPlaying?.line }

    @ObservationIgnored private var adapter: any Adapter = ICYAdapter()
    /// Counts starts and stops, so that a late resolve result for an earlier start is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var resolveTask: Task<Void, Never>?
    @ObservationIgnored private var websiteTask: Task<Void, Never>?
    @ObservationIgnored private var websites: [URL: URL] = [:]
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let metadata = MetadataReceiver()
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var itemObserver: NSKeyValueObservation?
    @ObservationIgnored private var itemOutput: AVPlayerItemMetadataOutput?
    @ObservationIgnored private var titleTask: Task<Void, Never>?
    @ObservationIgnored private var itemTokens: [any NSObjectProtocol] = []
    @ObservationIgnored private var wakeToken: (any NSObjectProtocol)?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var retries = 0
    private let log = Logger(subsystem: Log.subsystem, category: "player")

    private static let lastStationKey = "lastStationURL"

    init() {
        titleTask = Task { [weak self, titles = metadata.titles] in
            for await raw in titles { self?.received(title: raw) }
        }
        statusObserver = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.syncState() }
        }
        wakeToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartAfterWake() }
        }
    }

    // MARK: Commands

    func play(_ station: Station) {
        self.station = station
        adapter = Adapters.adapter(for: station.url)
        UserDefaults.standard.set(station.url.absoluteString, forKey: Self.lastStationKey)
        retries = 0
        lookUpWebsite(for: station)
        start()
    }

    func stop() {
        log.info("stop")
        generation += 1
        resolveTask?.cancel()
        retryTask?.cancel()
        detachItem()
        player.replaceCurrentItem(with: nil)
        state = .stopped
        nowPlaying = nil
    }

    /// Stops when active. Otherwise plays the current, the last or the first station.
    func toggle(in stations: [Station]) {
        if isActive {
            stop()
        } else if let next = station ?? lastStation(in: stations) ?? stations.first {
            play(next)
        }
    }

    /// Takes over the edited entry of the current station after the station file reloads.
    func adopt(_ stations: [Station]) {
        guard let station, let fresh = stations.first(where: { $0.url == station.url }) else { return }
        self.station = fresh
        website = fresh.website ?? websites[fresh.url]
    }

    // MARK: Stream

    /// Resolves the channel through its adapter, then plays the result.
    private func start() {
        guard let station else { return }
        retryTask?.cancel()
        resolveTask?.cancel()
        detachItem()
        player.replaceCurrentItem(with: nil)
        nowPlaying = nil
        state = .connecting
        generation += 1
        let current = generation
        let adapter = self.adapter
        log.info("play \(station.name, privacy: .public) \(station.url.absoluteString, privacy: .public)")

        resolveTask = Task { [weak self] in
            do {
                let playable = try await adapter.resolve(station)
                self?.attach(playable, generation: current)
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.generation == current else { return }
                self.streamFailed(error.localizedDescription)
            }
        }
    }

    private func attach(_ playable: Playable, generation current: Int) {
        guard generation == current, state != .stopped else { return }
        let item = AVPlayerItem(url: playable.url)
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(metadata, queue: .main)
        item.add(output)
        itemOutput = output

        itemObserver = item.observe(\.status) { [weak self] _, _ in
            Task { @MainActor in self?.syncItemStatus() }
        }
        let center = NotificationCenter.default
        for name in [AVPlayerItem.failedToPlayToEndTimeNotification, AVPlayerItem.didPlayToEndTimeNotification] {
            itemTokens.append(center.addObserver(forName: name, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.streamFailed("stream ended") }
            })
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    private func detachItem() {
        itemObserver?.invalidate()
        itemObserver = nil
        // A dropped stream must not send late titles for the next station.
        itemOutput?.setDelegate(nil, queue: nil)
        itemOutput = nil
        itemTokens.forEach(NotificationCenter.default.removeObserver)
        itemTokens = []
    }

    private func syncState() {
        guard state != .stopped else { return }
        switch player.timeControlStatus {
        case .playing:
            state = .playing
            retries = 0
        case .waitingToPlayAtSpecifiedRate:
            if state == .playing { state = .connecting }
        default:
            break
        }
    }

    private func syncItemStatus() {
        guard let item = player.currentItem, item.status == .failed else { return }
        streamFailed(item.error?.localizedDescription ?? "stream failed")
    }

    /// Waits 2, 4, 8 … up to 60 seconds, then connects again.
    private func streamFailed(_ reason: String) {
        guard state != .stopped, station != nil else { return }
        let delay = min(60, 2 << min(retries, 5))
        log.error("\(reason, privacy: .public); retry in \(delay) s")
        retries += 1
        detachItem()
        player.replaceCurrentItem(with: nil)
        state = .retrying(reason)
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    private func restartAfterWake() {
        guard isActive else { return }
        log.info("wake: restart stream")
        retries = 0
        start()
    }

    private func received(title raw: String) {
        log.debug("stream title \(raw, privacy: .public)")
        // Nil from the adapter keeps the previous value on screen.
        guard let station, let value = adapter.nowPlaying(for: .icyTitle(raw), on: station) else { return }
        nowPlaying = value
    }

    /// Finds the website next to the playback and keeps it per channel.
    private func lookUpWebsite(for station: Station) {
        websiteTask?.cancel()
        if let known = station.website ?? websites[station.url] {
            website = known
            return
        }
        website = nil
        let adapter = self.adapter
        websiteTask = Task { [weak self] in
            guard let found = await adapter.website(for: station), !Task.isCancelled, let self else { return }
            self.websites[station.url] = found
            if self.station?.url == station.url { self.website = found }
        }
    }

    private func lastStation(in stations: [Station]) -> Station? {
        guard let saved = UserDefaults.standard.string(forKey: Self.lastStationKey) else { return nil }
        return stations.first { $0.url.absoluteString == saved }
    }
}

/// Receives the timed metadata of the stream and passes on the ICY StreamTitle.
nonisolated final class MetadataReceiver: NSObject, AVPlayerItemMetadataOutputPushDelegate, Sendable {
    let titles: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation

    override init() {
        (titles, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        super.init()
    }

    func metadataOutput(
        _ output: AVPlayerItemMetadataOutput,
        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
        from track: AVPlayerItemTrack?
    ) {
        let items = groups.flatMap(\.items).filter { $0.identifier == .icyMetadataStreamTitle }
        guard let last = items.last else { return }
        // AVMetadataItem is immutable (AVMutableMetadataItem is the mutable
        // subclass), but the SDK does not mark it Sendable.
        nonisolated(unsafe) let item = last
        Task { [continuation] in
            if let title = try? await item.load(.stringValue) { continuation.yield(title) }
        }
    }
}
