import SwiftUI
import UniformTypeIdentifiers

struct MenuLabel: View {
    let player: Player

    var body: some View {
        Image(systemName: player.isActive ? "radio.fill" : "radio")
    }
}

/// The menu: status lines, links, stations, playback controls, edit, settings, quit.
/// The sketches in the design note "Skala adapter design" show the two forms:
/// a live station, and an on-demand show with Pause and ±30 s.
struct MenuContent: View {
    let stations: StationList
    let player: Player
    let loginItem: LoginItem

    var body: some View {
        ForEach(statusLines, id: \.self) { Text($0) }
        if let title = player.title, player.state != .stopped {
            Button("Copy Title") { copy(title) }
                .keyboardShortcut("c")
        }
        if let website = player.website {
            Button(player.isOnDemand ? "Open Show Page" : "Open Website") { NSWorkspace.shared.open(website) }
                .keyboardShortcut("o")
        }
        if let link = player.nowPlaying?.link, player.state != .stopped {
            Button(link.host()?.hasSuffix("bandcamp.com") == true ? "Open Track on Bandcamp" : "Open Track Page") {
                NSWorkspace.shared.open(link)
            }
        }
        if !statusLines.isEmpty || player.website != nil {
            Divider()
        }
        ForEach(stations.stations) { station in
            Toggle(station.name, isOn: isSelected(station))
        }
        if let problem = stations.problem {
            Text(problem)
        } else if stations.stations.isEmpty {
            Text("No stations")
        }
        Divider()
        Button(playLabel) {
            player.toggle(in: stations.stations)
        }
        .disabled(stations.stations.isEmpty && player.station == nil)
        if player.isOnDemand, player.state != .stopped {
            Button("Back 30 s") { player.skip(by: -30) }
            Button("Forward 30 s") { player.skip(by: 30) }
            Button("Skip") { player.skipTrack() }
        }
        Button("Edit Stations…", action: openStationFile)
        Toggle("Launch at Login", isOn: Binding(
            get: { loginItem.isEnabled },
            set: { loginItem.setEnabled($0) }
        ))
        Divider()
        Button("Quit Skala") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Live: one line with station and title. On demand: show, track, position.
    private var statusLines: [String] {
        guard let station = player.station else { return [] }
        let head: String
        switch player.state {
        case .stopped:
            return player.notice.map { [Self.shortened("\(station.name) – \($0)")] } ?? []
        case .connecting where player.showTitle == nil:
            return [Self.shortened("\(station.name) – connecting…")]
        case .retrying(let reason):
            return [Self.shortened("\(station.name) – \(reason), retrying…")]
        default:
            head = player.showTitle.map { "\(station.name) – \($0)" } ?? station.name
        }
        guard player.isOnDemand else {
            return [Self.shortened(player.title.map { "\(station.name) – \($0)" } ?? head)]
        }
        var lines = [Self.shortened(head)]
        if let title = player.title { lines.append(Self.shortened(title)) }
        if let duration = player.duration {
            let paused = player.state == .paused ? " – paused" : ""
            lines.append("\(Self.clock(player.position)) of \(Self.clock(duration))\(paused)")
        }
        return lines
    }

    private var playLabel: String {
        switch player.state {
        case .stopped: "Play"
        case .paused: "Resume"
        default: player.isOnDemand ? "Pause" : "Stop"
        }
    }

    /// Checked while the station plays or pauses. Clicking a paused show resumes it.
    private func isSelected(_ station: Station) -> Binding<Bool> {
        Binding(
            get: { player.state != .stopped && player.station?.url == station.url },
            set: { on in
                if on {
                    player.play(station)
                } else if player.state == .paused {
                    player.resume()
                } else {
                    player.stop()
                }
            }
        )
    }

    /// Opens the station file in the default text editor. The default app
    /// for .json is often Xcode, so Skala asks for the plain-text editor.
    private func openStationFile() {
        let workspace = NSWorkspace.shared
        if let editor = workspace.urlForApplication(toOpen: .plainText) {
            workspace.open([stations.fileURL], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        } else {
            workspace.open(stations.fileURL)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Keeps the menu narrow when a stream sends a long title.
    private static func shortened(_ text: String) -> String {
        text.count > 70 ? text.prefix(69) + "…" : text
    }

    /// 0:07:12 for a play position or a length.
    nonisolated static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }
}
