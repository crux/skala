import AVFoundation
import AppKit
import Observation
import os

/// Plays one channel at a time, through the adapter that claims its URL.
///
/// A live stream reconnects when it drops. An on-demand show can pause and
/// seek, remembers its position (D3), and at its end the next show follows.
/// After the Mac wakes from sleep, an active stream starts again.
@Observable
final class Player {
    nonisolated enum State: Equatable, Sendable {
        case stopped
        case connecting
        case playing
        case paused
        case retrying(String)
    }

    private(set) var station: Station?
    /// What the stream itself says: the ICY title, or the track of an on-demand timeline.
    private(set) var streamValue: NowPlaying?
    /// The page of the on-demand item that plays, for example a show page.
    private(set) var page: URL?
    private(set) var state: State = .stopped
    /// The title of an on-demand show, for example "Rosetta, 4 Dec 2026".
    private(set) var showTitle: String?
    /// The length of an on-demand show. Nil for a live stream.
    private(set) var duration: TimeInterval?
    /// The play position of an on-demand show, updated every second.
    private(set) var position: TimeInterval = 0
    /// Counts jumps of the play position (start, pause, resume, seek), so Control Center can follow.
    private(set) var playheadJumps = 0
    /// Why the channel stopped by itself, for example "all heard". Cleared at the next play.
    private(set) var notice: String?
    /// True when the channel stopped because everything is heard (D8). Then
    /// "Play Again from the Start" is offered.
    private(set) var allHeard = false
    /// What the current channel holds around this item, for the window (W3).
    private(set) var contents: [ContentItem] = []
    private(set) var isMuted = false

    /// Playing, or about to play. False when stopped or paused.
    var isActive: Bool { state != .stopped && state != .paused }
    var isOnDemand: Bool { duration != nil }
    /// For Open Website: the station's own override, else the page of the item
    /// that plays, else the website the store found (augmentation).
    var website: URL? {
        guard let station else { return nil }
        return station.website ?? page ?? info.website(station.url)
    }
    /// One line for the menu and for Copy Title.
    var title: String? { nowPlaying?.line }

    /// What the sources say. For a live station a provider's fact wins when
    /// there is one (the ARD programme service): artist, title and cover instead
    /// of a raw ICY line. Otherwise the stream's own value. History records this.
    var sourceValue: NowPlaying? {
        if !isOnDemand, state != .stopped, let station, let live = info.nowPlaying(station.url) { return live }
        return streamValue
    }

    /// What the screens show: the source value, with a guess that a catalogue confirmed (A6).
    var nowPlaying: NowPlaying? { info.confirmed(sourceValue) }

    @ObservationIgnored private var adapter: any Adapter = ICYAdapter()
    @ObservationIgnored private var playable: Playable?
    /// Counts starts and stops, so that a late resolve result for an earlier start is dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var resolveTask: Task<Void, Never>?
    /// The store of facts. The player asks it for the station's website.
    @ObservationIgnored private let info: InfoStore
    /// The live need of the playing station, while a provider can fill it.
    @ObservationIgnored private var watching: Key?
    /// A seek that waits until the new item is ready to play.
    @ObservationIgnored private var pendingSeek: TimeInterval?
    /// True while a seek runs. The clock ticks still report the old position then.
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var seekToken = 0
    /// The items left in this channel, by end or Skip, newest last. "Previous" takes them back.
    @ObservationIgnored private var history: [String] = []
    /// The item the user chose in the window, for the next resolve.
    @ObservationIgnored private var preferredItem: String?
    /// The next start begins at the channel's first item and clears its heard marks.
    @ObservationIgnored private var fromStart = false
    @ObservationIgnored private var lastSaved: TimeInterval = 0
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let metadata = MetadataReceiver()
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var itemObserver: NSKeyValueObservation?
    @ObservationIgnored private var itemOutput: AVPlayerItemMetadataOutput?
    @ObservationIgnored private var titleTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var itemTokens: [any NSObjectProtocol] = []
    @ObservationIgnored private var wakeToken: (any NSObjectProtocol)?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var retries = 0
    private let log = Logger(subsystem: Log.subsystem, category: "player")

    private static let lastStationKey = "lastStationURL"
    private static let seekScale: CMTimeScale = 600

    init(info: InfoStore) {
        self.info = info
        titleTask = Task { [weak self, titles = metadata.titles] in
            for await raw in titles { self?.received(title: raw) }
        }
        // KVO and seek completions may arrive on any thread: @Sendable keeps these
        // closures off the main actor, and they hop to it themselves.
        statusObserver = player.observe(\.timeControlStatus) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.syncState() }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: Self.seekScale), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        wakeToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartAfterWake() }
        }
    }

    // MARK: Commands

    func play(_ station: Station) {
        savePosition()
        streamValue = nil
        notice = nil
        allHeard = false
        history = []
        clearShow()
        self.station = station
        adapter = Adapters.adapter(for: station.url)
        UserDefaults.standard.set(station.url.absoluteString, forKey: Self.lastStationKey)
        retries = 0
        info.need(.website(station.url), priority: .playing)
        watchNowPlaying(of: station)
        start()
    }

    func stop() {
        log.info("stop")
        watchNowPlaying(of: nil)
        savePosition()
        generation += 1
        resolveTask?.cancel()
        retryTask?.cancel()
        detachItem()
        player.replaceCurrentItem(with: nil)
        state = .stopped
        streamValue = nil
        clearShow()
    }

    /// Pauses an on-demand show. A live stream has no pause; it stops.
    func pause() {
        guard state != .paused else { return }
        guard isOnDemand, isActive else { return stop() }
        player.pause()
        savePosition()
        state = .paused
        playheadJumps += 1
    }

    func resume() {
        guard state == .paused else { return }
        player.play()
        state = .connecting
        playheadJumps += 1
    }

    /// Plays, pauses or stops, depending on the state and the kind of channel.
    func toggle(in stations: [Station]) {
        switch state {
        case .playing, .connecting, .retrying:
            pause()
        case .paused:
            resume()
        case .stopped:
            if let next = station ?? lastStation(in: stations) ?? stations.first { play(next) }
        }
    }

    /// Jumps within an on-demand show, for example by 30 seconds.
    func skip(by seconds: TimeInterval) {
        guard let duration, state != .stopped else { return }
        seek(to: min(max(0, position + seconds), max(0, duration - 1)))
    }

    /// Previous (media key, D11): back to the start of the current track, or
    /// within its first seconds to the track before. At the start of an item,
    /// the item played before it comes back: the previous album of a Daily
    /// article, or the previous show of a series.
    func previousTrack() {
        guard let playable, isOnDemand, state != .stopped else { return }
        if playable.isAtStart(position), let previous = history.popLast() {
            log.info("previous: back to \(previous, privacy: .public)")
            savePosition()
            PlaybackMemory.unmarkFinished(previous)
            streamValue = nil
            clearShow()
            start()
        } else {
            seek(to: playable.restart(at: position))
        }
    }

    /// After "all heard": the channel starts over at its first item. The heard
    /// marks of that item and of its content (the albums of the article) are
    /// cleared, so the sampler goes on through them again.
    func playAgainFromStart() {
        guard let station else { return }
        fromStart = true
        play(station)
    }

    /// A click in the channel content of the window (W3): a track of the show is a
    /// seek; an album of a Daily article starts that item, heard or not.
    func jump(to item: ContentItem) {
        guard let playable, state != .stopped else { return }
        switch item.target {
        case .position(let start):
            seek(to: start)
        case .item(let id) where id == playable.id:
            seek(to: 0)
        case .item(let id):
            log.info("jump to \(id, privacy: .public)")
            savePosition()
            if let current = playable.id { history.append(current) }
            preferredItem = id
            streamValue = nil
            clearShow()
            start()
        }
    }

    /// True for the line of the content that plays now.
    func isCurrent(_ item: ContentItem) -> Bool {
        switch item.target {
        case .position(let start): playable?.segment(at: position)?.start == start
        case .item(let id): playable?.id == id
        }
    }

    /// Heard: a track before the current one in a show, or a finished album.
    func isHeard(_ item: ContentItem) -> Bool {
        switch item.target {
        case .position(let start): start < (playable?.segment(at: position)?.start ?? 0)
        case .item(let id): PlaybackMemory.isFinished(id)
        }
    }

    /// A position chosen on the slider of the window.
    func scrub(to seconds: TimeInterval) {
        guard let duration, state != .stopped else { return }
        seek(to: min(max(0, seconds), max(0, duration - 1)))
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
    }

    /// Skip (D9): the next track. Inside a show it jumps to the next track's start;
    /// at the last track the item counts as heard and the next one plays.
    func skipTrack() {
        guard let playable, isOnDemand, state != .stopped else { return }
        if let next = playable.segment(after: position) {
            seek(to: next.start)
        } else {
            reachedEnd()
        }
    }

    /// Takes over the edited entry of the current station after the station file reloads.
    func adopt(_ stations: [Station]) {
        guard let station, let fresh = stations.first(where: { $0.url == station.url }) else { return }
        self.station = fresh
    }

    /// The play position for Control Center, read without observation.
    func currentPosition() -> TimeInterval {
        guard !seeking, pendingSeek == nil else { return position }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : position
    }

    // MARK: Stream

    /// Resolves the channel through its adapter, then plays the result.
    private func start() {
        guard let station else { return }
        retryTask?.cancel()
        resolveTask?.cancel()
        detachItem()
        player.replaceCurrentItem(with: nil)
        state = .connecting
        generation += 1
        let current = generation
        let adapter = self.adapter
        let preferred = preferredItem
        preferredItem = nil
        let startOver = fromStart
        fromStart = false
        log.info("play \(station.name, privacy: .public) \(station.url.absoluteString, privacy: .public)")

        resolveTask = Task { [weak self] in
            do {
                let playable = if startOver {
                    try await adapter.resolveFromStart(station)
                } else if let preferred {
                    try await adapter.resolve(station, preferring: preferred)
                } else {
                    try await adapter.resolve(station)
                }
                if startOver { Self.forget(playable) }
                self?.attach(playable, generation: current)
            } catch is CancellationError {
                return
            } catch let error as AdapterError where error.endsChannel {
                guard let self, self.generation == current else { return }
                self.log.info("\(station.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                self.stop()
                self.notice = error.localizedDescription
                self.allHeard = error == .allHeard
            } catch {
                guard let self, self.generation == current else { return }
                self.streamFailed(error.localizedDescription)
            }
        }
    }

    /// Clears the heard marks and positions of an item and of the items it holds.
    nonisolated private static func forget(_ playable: Playable) {
        var ids = playable.id.map { [$0] } ?? []
        for item in playable.contents {
            if case .item(let id) = item.target { ids.append(id) }
        }
        for id in ids { PlaybackMemory.unmarkFinished(id) }
    }

    private func attach(_ playable: Playable, generation current: Int) {
        guard generation == current, state != .stopped else { return }
        let sameShow = playable.id != nil && playable.id == self.playable?.id
        self.playable = playable
        showTitle = playable.title
        contents = playable.contents
        page = playable.page
        if case .onDemand(let length) = playable.mode {
            duration = length
            // A retry continues where the stream dropped; a new start where the memory says.
            let resume = sameShow ? position : playable.id.flatMap(PlaybackMemory.position(for:)) ?? 0
            position = resume < length - 30 ? resume : 0
            pendingSeek = position > 0 ? position : nil
        } else {
            showTitle = nil
            duration = nil
            position = 0
            streamValue = nil
        }
        lastSaved = position
        updateSegment()

        let item = AVPlayerItem(url: playable.url)
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(metadata, queue: .main)
        item.add(output)
        itemOutput = output

        itemObserver = item.observe(\.status) { @Sendable [weak self] _, _ in
            Task { @MainActor in self?.syncItemStatus() }
        }
        let center = NotificationCenter.default
        itemTokens.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.streamFailed("stream ended") }
        })
        itemTokens.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reachedEnd() }
        })
        player.replaceCurrentItem(with: item)
        player.play()
        playheadJumps += 1
    }

    private func detachItem() {
        itemObserver?.invalidate()
        itemObserver = nil
        // A dropped stream must not send late titles for the next station.
        itemOutput?.setDelegate(nil, queue: nil)
        itemOutput = nil
        itemTokens.forEach(NotificationCenter.default.removeObserver)
        itemTokens = []
        pendingSeek = nil
    }

    private func clearShow() {
        playable = nil
        page = nil
        contents = []
        showTitle = nil
        duration = nil
        position = 0
    }

    private func syncState() {
        guard state != .stopped, state != .paused else { return }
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
        guard let item = player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            if let target = pendingSeek {
                pendingSeek = nil
                performSeek(target)
                playheadJumps += 1
            }
        case .failed:
            streamFailed(item.error?.localizedDescription ?? "stream failed")
        default:
            break
        }
    }

    /// A live stream that ends has dropped. A show that ends is finished, and the next one follows.
    private func reachedEnd() {
        guard let id = playable?.id else { return streamFailed("stream ended") }
        log.info("finished \(id, privacy: .public)")
        PlaybackMemory.markFinished(id)
        history.append(id)
        clearShow()
        streamValue = nil
        start()
    }

    /// Waits 2, 4, 8 … up to 60 seconds, then resolves and connects again.
    private func streamFailed(_ reason: String) {
        guard state != .stopped, station != nil else { return }
        savePosition()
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
        savePosition()
        retries = 0
        start()
    }

    // MARK: On-demand position

    private func tick(_ seconds: TimeInterval) {
        guard isOnDemand, state == .playing, seconds.isFinite, pendingSeek == nil, !seeking else { return }
        position = seconds
        updateSegment()
        if abs(seconds - lastSaved) >= 10 { savePosition() }
    }

    private func seek(to target: TimeInterval) {
        position = target
        if pendingSeek != nil {
            pendingSeek = target
        } else {
            performSeek(target)
        }
        updateSegment()
        savePosition()
        playheadJumps += 1
    }

    /// Seeks, and keeps the clock ticks out until the last of several quick seeks is done.
    private func performSeek(_ target: TimeInterval) {
        seeking = true
        seekToken += 1
        let token = seekToken
        player.seek(to: CMTime(seconds: target, preferredTimescale: Self.seekScale)) { @Sendable [weak self] _ in
            Task { @MainActor in
                guard let self, self.seekToken == token else { return }
                self.seeking = false
            }
        }
    }

    private func updateSegment() {
        guard let playable, !playable.timeline.isEmpty else { return }
        let value = playable.segment(at: position)?.value
        if value != streamValue { streamValue = value }
    }

    private func savePosition() {
        guard isOnDemand, let id = playable?.id else { return }
        PlaybackMemory.setPosition(position, for: id)
        lastSaved = position
    }

    // MARK: Titles and website

    private func received(title raw: String) {
        log.debug("stream title \(raw, privacy: .public)")
        // Nil from the adapter keeps the previous value on screen.
        guard let station, let value = adapter.nowPlaying(for: .icyTitle(raw), on: station) else { return }
        streamValue = value
    }

    /// Watches what plays on a live station, when a provider knows the station.
    private func watchNowPlaying(of station: Station?) {
        if let watching { info.unwatch(watching) }
        watching = nil
        guard let station else { return }
        let key = Key.nowPlaying(station.url)
        guard info.canProvide(key) else { return }
        info.watch(key, priority: .playing)
        watching = key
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
