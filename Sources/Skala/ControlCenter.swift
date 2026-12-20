import AppKit
import MediaPlayer
import Observation

/// Connects the player to Control Center, the media keys and the headphone buttons.
/// The keys control only what runs (design note D11): play, pause, stop, and for
/// an on-demand channel next and previous track. Switching stations is the job
/// of the menu and the window.
final class ControlCenter {
    private let player: Player
    private let stations: StationList
    private let lists: ChannelLists
    private let info: InfoStore

    init(player: Player, stations: StationList, lists: ChannelLists, info: InfoStore) {
        self.player = player
        self.stations = stations
        self.lists = lists
        self.info = info
        registerCommands()
        track()
    }

    private func registerCommands() {
        let commands = MPRemoteCommandCenter.shared()
        handle(commands.togglePlayPauseCommand) { $0.player.toggle(in: $0.allStations) }
        handle(commands.playCommand) { if !$0.player.isActive { $0.player.toggle(in: $0.allStations) } }
        // A show pauses, a live stream stops.
        handle(commands.pauseCommand) { $0.player.pause() }
        handle(commands.stopCommand) { $0.player.stop() }
        handle(commands.nextTrackCommand) { $0.player.skipTrack() }
        handle(commands.previousTrackCommand) { $0.player.previousTrack() }
    }

    /// The stations of the file and of the dynamic lists, for "play" without a current station.
    private var allStations: [Station] { stations.stations + lists.allStations }

    private func handle(_ command: MPRemoteCommand, _ action: @escaping @Sendable @MainActor (ControlCenter) -> Void) {
        command.isEnabled = true
        command.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in
                if let self { action(self) }
            }
            return .success
        }
    }

    /// Updates the Now Playing info now and again on each change of the player.
    private func track() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
    }

    private func update() {
        let center = MPNowPlayingInfoCenter.default()
        // Skala claims Now Playing only after the first station played.
        guard let station = player.station else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: player.nowPlaying?.text ?? player.showTitle ?? station.name,
            MPNowPlayingInfoPropertyIsLiveStream: !player.isOnDemand,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        // A track shows its artist, with the station as album. Other values show the station.
        if let value = player.nowPlaying {
            info[MPMediaItemPropertyArtist] = value.artist ?? station.name
            if value.artist != nil { info[MPMediaItemPropertyAlbumTitle] = station.name }
        }
        // A show has a length and a position. Control Center moves the position on by itself
        // and needs an update only at each jump (playheadJumps).
        _ = player.playheadJumps
        // Next and previous track exist only within an on-demand channel.
        let commands = MPRemoteCommandCenter.shared()
        commands.nextTrackCommand.isEnabled = player.isOnDemand
        commands.previousTrackCommand.isEnabled = player.isOnDemand
        if let duration = player.duration {
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player.currentPosition()
            info[MPNowPlayingInfoPropertyPlaybackRate] = player.state == .playing ? 1.0 : 0.0
        }
        // A track without a cover of its own asks the music catalogues for one.
        if let key = Key.recording(of: player.nowPlaying) { self.info.need(key, priority: .playing) }
        info[MPMediaItemPropertyArtwork] = Self.mediaArtwork(artwork(for: self.info.cover(of: player.nowPlaying)))
        center.nowPlayingInfo = info
        // Paused, not stopped: the play key then still reaches Skala.
        center.playbackState = switch player.state {
        case .playing, .connecting: .playing
        case .retrying: .interrupted
        case .stopped, .paused: .paused
        }
    }

    // MARK: Artwork

    /// The album art of the current track, from the store of facts. Control
    /// Center posts a need for it; when the image arrives, the observation of the
    /// store runs update() again. The Skala icon stands in for a live station
    /// without artwork, and while an image loads.
    private func artwork(for url: URL?) -> NSImage {
        let icon = NSApp.applicationIconImage ?? NSImage()
        guard let url else { return icon }
        info.need(.image(url), priority: .playing)
        return info.image(url) ?? icon
    }

    /// The system calls the handler on its own background queue, not on the main
    /// thread. So the closure must not inherit the main-actor isolation of this
    /// class: an isolated closure fails its runtime check there and crashes.
    nonisolated static func mediaArtwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }
}
