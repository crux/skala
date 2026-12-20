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

    var body: some View {
        List {
            Section(title) {
                if let problem { Text(problem).foregroundStyle(.secondary) }
                ForEach(channels) { StationRow(station: $0, player: player).padding(.vertical, 3) }
            }
        }
    }
}
