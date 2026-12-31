import AppKit
import SwiftUI

/// The content of the current channel (W3): the tracks of a show or the albums
/// of a Daily article, read-only with heard marks. A click jumps there.
struct ContentList: View {
    let player: Player
    let info: InfoStore
    let history: History

    var body: some View {
        if let station = player.station, player.state != .stopped {
            if player.contents.isEmpty {
                LiveTrackList(player: player, info: info, history: history, station: station)
            } else {
                ScrollViewReader { proxy in
                    List {
                        Section(StatusMenu.head(station: station.name, show: player.showTitle)) {
                            ForEach(player.contents) { item in contentRow(item).id(item.id) }
                        }
                    }
                    .onChange(of: player.nowPlaying) {
                        if let current = player.contents.first(where: player.isCurrent) {
                            withAnimation { proxy.scrollTo(current.id, anchor: .center) }
                        }
                    }
                }
            }
        } else if let station = player.station, player.allHeard {
            // D8: the channel stopped because everything is heard. It starts over only on request.
            VStack(spacing: 10) {
                Text(station.name).font(.title2).multilineTextAlignment(.center)
                Text("All heard.").foregroundStyle(.secondary)
                Button("Play Again from the Start") { player.playAgainFromStart() }
                    .buttonStyle(.borderedProminent)
                Text("Plays the newest article or show again, with its heard marks cleared. A click on an album in the list then plays that one.")
                    .font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center).frame(maxWidth: 360)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Text("Nothing plays. Choose a station or a group.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func contentRow(_ item: ContentItem) -> some View {
        let current = player.isCurrent(item)
        let heard = player.isHeard(item)
        return Button { player.jump(to: item) } label: {
            HStack(spacing: 10) {
                Image(systemName: current ? "speaker.wave.2.fill" : heard ? "checkmark" : "circle")
                    .foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).lineLimit(1).fontWeight(current ? .semibold : .regular)
                    if let artist = item.artist { Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
            }
            .foregroundStyle(heard && !current ? .secondary : .primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }
}

/// The channels of a group. A click plays one.
struct ChannelList: View {
    let title: String
    let player: Player
    let channels: [Station]
    let problem: String?
    /// A click shows the channel as a preview; what plays keeps playing (B2).
    let preview: (Station) -> Void

    var body: some View {
        List {
            Section(title) {
                if let problem { Text(problem).foregroundStyle(.secondary) }
                ForEach(channels) { ChannelRow(station: $0, player: player, preview: preview).padding(.vertical, 3) }
            }
        }
    }
}

/// A channel of a group (B2): a click looks, a double click or ▶ plays.
struct ChannelRow: View {
    let station: Station
    let player: Player
    let preview: (Station) -> Void
    @State private var hovering = false

    private var playing: Bool { player.state != .stopped && player.station?.url == station.url }

    var body: some View {
        HStack {
            Text(station.name).lineLimit(1)
            Spacer()
            if playing {
                Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
            } else if hovering {
                Button { ChannelPreview.play(station, player: player) } label: { Image(systemName: "play.fill") }
                    .buttonStyle(.borderless)
                    .help("Play")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { ChannelPreview.play(station, player: player) }
        .onTapGesture { preview(station) }
        .onHover { hovering = $0 }
    }
}

/// A channel of a group, before it plays (B2): what it is, and Play. The
/// current channel keeps playing until Play is pressed. The items of the
/// channel (its shows or albums) follow with the next step (B3).
struct ChannelPreview: View {
    let station: Station
    let group: String
    let player: Player
    let back: () -> Void

    private var playing: Bool { player.state != .stopped && player.station?.url == station.url }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: back) { Label(group, systemImage: "chevron.left") }
                .buttonStyle(.link)
                .keyboardShortcut(.cancelAction)
                .padding([.top, .horizontal])
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: Self.symbol(for: station.url))
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                    .frame(width: 64, height: 64)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(station.name).font(.title2).lineLimit(3)
                    Text(Self.kind(of: station.url)).foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        if playing {
                            Label("Playing", systemImage: "speaker.wave.2.fill").foregroundStyle(.tint)
                        } else {
                            Button("Play") { Self.play(station, player: player) }
                                .buttonStyle(.borderedProminent)
                                .keyboardShortcut(.defaultAction)
                        }
                        let page = station.website ?? station.url
                        Button(TrackCard.label(for: page)) { NSWorkspace.shared.open(page) }
                            .buttonStyle(.link)
                    }
                    .padding(.top, 6)
                }
            }
            .padding()
            Divider()
            Text(Self.note(for: station.url))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding()
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Plays the channel. On the playing channel it does nothing, and a paused
    /// show resumes (4b), as a click on a station in the sidebar.
    static func play(_ station: Station, player: Player) {
        guard player.station?.url == station.url, player.state != .stopped else { return player.play(station) }
        if player.state == .paused { player.resume() }
    }

    static func kind(of url: URL) -> String {
        if BandcampAdapter().matches(url) { return "Bandcamp Radio series" }
        switch DailyAdapter.form(of: url) {
        case .article?: return "Bandcamp Daily article"
        case .section?: return "Bandcamp Daily section"
        case nil: return "Live stream · \(url.host() ?? url.absoluteString)"
        }
    }

    static func symbol(for url: URL) -> String {
        if BandcampAdapter().matches(url) { return "radio" }
        return DailyAdapter.form(of: url) == nil ? "antenna.radiowaves.left.and.right" : "newspaper"
    }

    /// What Play does for this kind of channel.
    static func note(for url: URL) -> String {
        if BandcampAdapter().matches(url) {
            return "Play starts the newest show that you have not finished, where you left it. At its end the next older show follows."
        }
        if DailyAdapter.form(of: url) != nil {
            return "Play starts the first album that you have not heard: one track per album, the editors' pick, in the order of the article."
        }
        return "Play starts the live stream."
    }
}
