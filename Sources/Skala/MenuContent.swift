import SwiftUI
import UniformTypeIdentifiers

struct MenuLabel: View {
    let player: Player

    var body: some View {
        Image(systemName: player.isActive ? "radio.fill" : "radio")
    }
}

/// The menu: status line, stations, play/stop, edit, quit.
struct MenuContent: View {
    let stations: StationList
    let player: Player

    var body: some View {
        if let status {
            Text(status)
            Divider()
        }
        ForEach(stations.stations) { station in
            Toggle(station.name, isOn: isPlaying(station))
        }
        if let problem = stations.problem {
            Text(problem)
        } else if stations.stations.isEmpty {
            Text("No stations")
        }
        Divider()
        Button(player.isActive ? "Stop" : "Play") {
            player.toggle(in: stations.stations)
        }
        .disabled(stations.stations.isEmpty && player.station == nil)
        Button("Edit Stations…", action: openStationFile)
        Divider()
        Button("Quit Skala") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var status: String? {
        guard let station = player.station else { return nil }
        let line: String? = switch player.state {
        case .stopped: nil
        case .connecting: "\(station.name) – connecting…"
        case .playing: player.title.map { "\(station.name) – \($0)" } ?? station.name
        case .retrying(let reason): "\(station.name) – \(reason), retrying…"
        }
        return line.map(Self.shortened)
    }

    private func isPlaying(_ station: Station) -> Binding<Bool> {
        Binding(
            get: { player.isActive && player.station?.url == station.url },
            set: { on in on ? player.play(station) : player.stop() }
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

    /// Keeps the menu narrow when a stream sends a long title.
    private static func shortened(_ text: String) -> String {
        text.count > 70 ? text.prefix(69) + "…" : text
    }
}
