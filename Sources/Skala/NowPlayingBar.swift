import AppKit
import SwiftUI

/// Now playing at the bottom: artwork, titles, position, controls and links.
struct NowPlayingBar: View {
    let player: Player
    let info: InfoStore
    let history: History
    let allStations: [Station]
    /// The Now Playing column on the right (B1) and its switch.
    let panelShown: Bool
    let togglePanel: () -> Void
    @Environment(Likes.self) private var likes
    @State private var scrub: Double?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            artwork.frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(player.nowPlaying?.text ?? player.showTitle ?? player.station?.name ?? "Skala")
                    .font(.headline).lineLimit(1)
                if let artist = player.nowPlaying?.artist { Text(artist).foregroundStyle(.secondary).lineLimit(1) }
                if let station = player.station {
                    Text(StatusMenu.head(station: station.name, show: player.showTitle))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let duration = player.duration { progress(duration) }
                controls
                links
            }
        }
        .padding(14)
        .background(.bar)
    }

    @ViewBuilder
    private var artwork: some View {
        if let url = info.cover(of: player.nowPlaying) {
            StoreImage(info: info, url: url)
                .modifier(CatalogueMark(recording: info.recording(of: player.sourceValue)))
                .modifier(TrackCardOnClick(info: info, value: player.sourceValue, played: playing))
        } else {
            Image(nsImage: NSApp.applicationIconImage).resizable()
        }
    }

    /// The current item for the track card: since when it plays, from the history.
    private var playing: Played { .current(player: player, history: history) }

    private func progress(_ duration: TimeInterval) -> some View {
        HStack(spacing: 8) {
            Text(StatusMenu.clock(scrub ?? player.position)).monospacedDigit()
            Slider(value: Binding(get: { scrub ?? player.position }, set: { scrub = $0 }), in: 0...max(duration, 1)) { editing in
                if !editing, let target = scrub {
                    player.scrub(to: target)
                    scrub = nil
                }
            }
            Text(StatusMenu.clock(duration)).monospacedDigit()
        }
        .font(.caption)
    }

    private var controls: some View {
        HStack(spacing: 18) {
            // A live stream has no position: ±30 s and Skip appear only on demand (4b).
            if player.isOnDemand {
                Button { player.skip(by: -30) } label: { Image(systemName: "gobackward.30") }.help("Back 30 s")
            }
            Button { player.toggle(in: allStations) } label: { Image(systemName: playSymbol).font(.title2) }
                .help(player.isActive ? (player.isOnDemand ? "Pause" : "Stop") : "Play")
            if player.isOnDemand {
                Button { player.skip(by: 30) } label: { Image(systemName: "goforward.30") }.help("Forward 30 s")
                Button { player.skipTrack() } label: { Image(systemName: "forward.end.fill") }.help("Skip")
            }
            Spacer()
            if player.state != .stopped, let value = player.sourceValue {
                let liked = likes.isLiked(value, played: playing, info: info)
                Button { likes.toggle(value, played: playing, info: info) } label: {
                    Image(systemName: liked ? "heart.fill" : "heart").foregroundStyle(liked ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                }
                .help(liked ? "Take the like back" : "Like (⌘L in the menu)")
            }
            Button { player.toggleMute() } label: {
                Image(systemName: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .help(player.isMuted ? "Unmute" : "Mute")
            Button(action: togglePanel) { Image(systemName: "sidebar.right") }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help(panelShown ? "Hide Now Playing (⌥⌘I)" : "Show Now Playing (⌥⌘I)")
        }
        .buttonStyle(.borderless)
        .padding(.top, 2)
    }

    private var playSymbol: String {
        guard player.isActive else { return "play.fill" }
        return player.isOnDemand ? "pause.fill" : "stop.fill"
    }

    private var links: some View {
        HStack(spacing: 14) {
            if let website = player.website {
                Button(StatusMenu.pageLabel(website, onDemand: player.isOnDemand)) { NSWorkspace.shared.open(website) }
            }
            if let link = player.nowPlaying?.link, player.state != .stopped {
                Button(StatusMenu.linkLabel(link)) { NSWorkspace.shared.open(link) }
            }
            if let title = player.title, player.state != .stopped {
                Button("Copy Title") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(title, forType: .string)
                }
            }
        }
        .buttonStyle(.link)
        .font(.caption)
    }
}
