import AppKit
import SwiftUI

/// Now Playing, the stations, and the groups. A station plays at a click; a group shows its channels.
struct Sidebar: View {
    let player: Player
    let stations: StationList
    let lists: ChannelLists
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            Label("Now Playing", systemImage: "waveform").tag(SidebarItem.nowPlaying)
            Label("Liked", systemImage: "heart").tag(SidebarItem.liked)
            let top = stations.entries.flatMap { entry -> [Station] in
                if case .station(let s) = entry { return [s] } else { return [] }
            }
            if !top.isEmpty {
                Section("Stations") {
                    ForEach(top) { StationRow(station: $0, player: player) }
                }
            }
            ForEach(Array(stations.entries.enumerated()), id: \.offset) { _, entry in
                switch entry {
                case .group(let name, let children):
                    Section {
                        groupRows(children, path: name)
                    } header: {
                        HStack {
                            Text(name)
                            if holdsCurrent(entry) { Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint) }
                        }
                    }
                case .dynamic(let name, _, _):
                    groupLabel(name, path: name, playing: holdsCurrent(entry))
                case .station:
                    EmptyView()
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func groupRows(_ children: [Entry], path: String) -> some View {
        ForEach(Array(children.enumerated()), id: \.offset) { _, child in
            switch child {
            case .station(let station):
                StationRow(station: station, player: player)
            case .group(let name, _), .dynamic(let name, _, _):
                groupLabel(name, path: "\(path)/\(name)", playing: holdsCurrent(child))
            }
        }
    }

    /// A group row; the speaker shows that one of its channels plays (4b).
    private func groupLabel(_ name: String, path: String, playing: Bool) -> some View {
        HStack {
            Label(name, systemImage: "list.bullet")
            Spacer()
            if playing { Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint) }
        }
        .tag(SidebarItem.group(path))
    }

    /// True when the playing channel is this entry or inside it.
    private func holdsCurrent(_ entry: Entry) -> Bool {
        guard player.state != .stopped, let current = player.station?.url else { return false }
        switch entry {
        case .station(let station): return station.url == current
        case .group(_, let children): return children.contains { holdsCurrent($0) }
        case .dynamic(_, let source, _): return lists.lists[source]?.contains { $0.url == current } ?? false
        }
    }
}

struct StationRow: View {
    let station: Station
    let player: Player

    var body: some View {
        Button(action: select) {
            HStack {
                Text(station.name).lineLimit(1)
                Spacer()
                if player.state != .stopped, player.station?.url == station.url {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A click plays the station. On the playing station it does nothing, so a
    /// double click does not restart the stream; a paused show resumes (4b).
    private func select() {
        guard player.station?.url == station.url, player.state != .stopped else { return player.play(station) }
        if player.state == .paused { player.resume() }
    }
}
