import AppKit
import SwiftUI

/// The media window (build step 4, design note W1–W3): an AppKit window with
/// SwiftUI content. While it is open, Skala has a Dock icon and is in Cmd-Tab
/// (W1). When it closes, Skala is a menu bar app again.
final class MainWindowController: NSObject, NSWindowDelegate {
    private let player: Player
    private let stations: StationList
    private let lists: ChannelLists
    private let info: InfoStore
    private let history: History
    private let likes: Likes
    private var window: NSWindow?

    init(player: Player, stations: StationList, lists: ChannelLists, info: InfoStore, history: History, likes: Likes) {
        self.player = player
        self.stations = stations
        self.lists = lists
        self.info = info
        self.history = history
        self.likes = likes
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    private func makeWindow() -> NSWindow {
        let root = MainView(player: player, stations: stations, lists: lists, info: info, history: history, likes: likes)
            .environment(likes)
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = "Skala"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 880, height: 580))
        window.contentMinSize = NSSize(width: 640, height: 420)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("SkalaMainWindow")
        return window
    }
}

/// What the sidebar selects: the content of the current channel, the likes, or a group by its path.
enum SidebarItem: Hashable {
    case nowPlaying
    case liked
    case group(String)
}

struct MainView: View {
    let player: Player
    let stations: StationList
    let lists: ChannelLists
    let info: InfoStore
    let history: History
    let likes: Likes
    @State private var selection: SidebarItem? = .nowPlaying

    var body: some View {
        NavigationSplitView {
            Sidebar(player: player, stations: stations, lists: lists, selection: $selection)
                .navigationSplitViewColumnWidth(min: 170, ideal: 210)
        } detail: {
            VStack(spacing: 0) {
                switch selection {
                case .group(let path):
                    ChannelList(title: path.components(separatedBy: "/").last ?? path, player: player,
                                channels: channels(at: path), problem: problem(at: path))
                case .liked:
                    LikedList(info: info, likes: likes)
                default:
                    ContentList(player: player, info: info, history: history)
                }
                Divider()
                NowPlayingBar(player: player, info: info, history: history, allStations: stations.stations + lists.allStations)
            }
        }
        .onChange(of: player.station?.url) { _, playing in followPlayback(to: playing) }
        // "All heard" (D8): Now Playing offers Play Again from the Start, also
        // when the channel was started from a group's list.
        .onChange(of: player.allHeard) { _, heard in
            if heard { selection = .nowPlaying }
        }
    }

    /// When another channel starts, from the sidebar, the menu or a key, the
    /// middle shows Now Playing again. A channel picked inside the group on
    /// screen, such as another Daily article, keeps the group.
    private func followPlayback(to playing: URL?) {
        guard case .group(let path)? = selection, let playing else { return }
        if !channels(at: path).contains(where: { $0.url == playing }) { selection = .nowPlaying }
    }

    private func channels(at path: String) -> [Station] {
        switch Self.entry(at: path, in: stations.entries) {
        case .group(_, let entries)?: entries.flatMap(\.stations)
        case .dynamic(_, let source, _)?: lists.lists[source] ?? []
        default: []
        }
    }

    private func problem(at path: String) -> String? {
        guard case .dynamic(_, let source, _)? = Self.entry(at: path, in: stations.entries),
              lists.lists[source]?.isEmpty ?? true else { return nil }
        return lists.problems[source] ?? "Loading…"
    }

    /// The group with this path, for example "Bandcamp/Daily".
    static func entry(at path: String, in entries: [Entry]) -> Entry? {
        var level = entries
        var found: Entry?
        for name in path.components(separatedBy: "/") {
            found = level.first { entry in
                switch entry {
                case .group(let n, _), .dynamic(let n, _, _): n == name
                case .station: false
                }
            }
            guard case .group(_, let children)? = found else { break }
            level = children
        }
        return found
    }
}
