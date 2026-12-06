import AVFoundation
import AppKit
import Observation
import os

/// Plays one station at a time. Reconnects when the stream drops and
/// restarts the stream after the Mac wakes from sleep.
@Observable
final class Player {
    enum State: Equatable, Sendable {
        case stopped
        case connecting
        case playing
        case retrying(String)
    }

    private(set) var station: Station?
    /// The stream title, after the station's ignoreTitles filter.
    private(set) var title: String?
    private(set) var state: State = .stopped

    var isActive: Bool { state != .stopped }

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
        UserDefaults.standard.set(station.url.absoluteString, forKey: Self.lastStationKey)
        retries = 0
        start()
    }

    func stop() {
        log.info("stop")
        retryTask?.cancel()
        detachItem()
        player.replaceCurrentItem(with: nil)
        state = .stopped
        title = nil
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
    }

    // MARK: Stream

    private func start() {
        guard let station else { return }
        retryTask?.cancel()
        detachItem()
        title = nil
        state = .connecting
        log.info("play \(station.name, privacy: .public) \(station.url.absoluteString, privacy: .public)")

        let item = AVPlayerItem(url: station.url)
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
        // An ignored title keeps the previous one on screen.
        if let shown = station?.displayTitle(raw) { title = shown }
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
