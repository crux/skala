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

    /// Makes the window wider, for example so that the Now Playing column fits.
    /// It stays on its screen: when it would reach over the right edge, it moves left.
    private func widen(by points: CGFloat) {
        guard let window, points > 0 else { return }
        var frame = window.frame
        frame.size.width += points
        if let screen = window.screen?.visibleFrame {
            frame.size.width = min(frame.width, screen.width)
            if frame.maxX > screen.maxX { frame.origin.x = max(screen.minX, screen.maxX - frame.width) }
        }
        window.setFrame(frame, display: true, animate: true)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    private func makeWindow() -> NSWindow {
        let root = MainView(player: player, stations: stations, lists: lists, info: info, history: history, likes: likes,
                            widen: { [weak self] points in self?.widen(by: points) })
            .environment(likes)
        let hosting = NSHostingController(rootView: root)
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = "Skala"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 1100, height: 620))
        window.contentMinSize = NSSize(width: 640, height: 420)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("SkalaMainWindow")
        return window
    }
}

/// What the sidebar selects for the middle column: the likes, or a group by its path.
enum SidebarItem: Hashable {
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
    /// Makes the window wider by the given points.
    let widen: (CGFloat) -> Void
    @State private var selection: SidebarItem?
    /// The channel of a group that the middle shows as a preview (B2).
    @State private var previewed: Station?
    /// The Now Playing column on the right (B1), on or off with ⌥⌘I.
    @AppStorage("showNowPlaying") private var showPanel = true
    /// Below this width of the detail, the Now Playing column hides by itself:
    /// browsing needs 300 points, the column 260, the divider a little.
    private static let panelMinimumWidth: CGFloat = 600
    /// The width of the detail, for the switch of the column.
    @State private var detailWidth: CGFloat = 0

    /// The column shows when it is on and there is room for it.
    private var panelVisible: Bool { showPanel && detailWidth >= Self.panelMinimumWidth }

    var body: some View {
        NavigationSplitView {
            Sidebar(player: player, stations: stations, lists: lists, selection: $selection)
                .navigationSplitViewColumnWidth(min: 170, ideal: 210)
        } detail: {
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    HSplitView {
                        browse.frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                        if panelVisible {
                            ContentList(player: player, info: info, history: history)
                                .frame(minWidth: 260, idealWidth: 340, maxWidth: 560, maxHeight: .infinity)
                        }
                    }
                    .onAppear { detailWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { _, width in detailWidth = width }
                }
                Divider()
                NowPlayingBar(player: player, info: info, history: history, allStations: stations.stations + lists.allStations,
                              panelShown: panelVisible, togglePanel: togglePanel)
            }
        }
        .onChange(of: selection) { previewed = nil }
        // "All heard" (D8): the Now Playing column offers Play Again from the Start.
        .onChange(of: player.allHeard) { _, heard in
            if heard, !panelVisible { togglePanel() }
        }
    }

    /// ⌥⌘I and the button in the bar. In a window too narrow for the column,
    /// "show" makes the window wider, so the column appears instead of nothing.
    private func togglePanel() {
        if panelVisible {
            showPanel = false
        } else {
            showPanel = true
            if detailWidth < Self.panelMinimumWidth { widen(Self.panelMinimumWidth - detailWidth + 80) }
        }
    }

    /// The middle column is for looking around (B): a group's channels, the
    /// preview of one of them, or the likes. What plays stays on the right.
    @ViewBuilder
    private var browse: some View {
        switch selection {
        case .group(let path):
            let name = path.components(separatedBy: "/").last ?? path
            if let previewed {
                ChannelPreview(station: previewed, group: name, player: player) { self.previewed = nil }
            } else {
                ChannelList(title: name, player: player, channels: channels(at: path), problem: problem(at: path)) {
                    previewed = $0
                }
            }
        case .liked:
            LikedList(info: info, likes: likes)
        case nil:
            Text("Choose a group to look at its channels. A station in the sidebar plays at a click.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
