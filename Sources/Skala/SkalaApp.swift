import SwiftUI

@main
struct SkalaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var app

    /// The menu bar item is AppKit (StatusMenu), so the app needs no SwiftUI
    /// scene of its own yet. The media window will be one.
    var body: some Scene {
        Settings { EmptyView() }
    }
}

/// Owns the model from launch on, so that the media keys work before the
/// menu opens for the first time.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The store of facts for the augmentation: website, images, channel lists.
    let info: InfoStore
    let history: History
    /// The likes, read from the history files (L1–L3).
    let likes: Likes
    let stations = StationList()
    let lists: ChannelLists
    let player: Player
    let loginItem = LoginItem()
    private var controlCenter: ControlCenter?
    private var statusMenu: StatusMenu?
    private var mainWindow: MainWindowController?

    override init() {
        info = InfoStore()
        lists = ChannelLists(info: info)
        player = Player(info: info)
        let logbook = Logbook(directory: Logbook.defaultDirectory)
        history = History(player: player, info: info, logbook: logbook)
        likes = Likes(logbook: logbook)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        stations.onReload = { [stations, lists, player] in
            player.adopt(stations.stations)
            lists.update(stations.sources)
        }
        stations.start()
        controlCenter = ControlCenter(player: player, stations: stations, lists: lists, info: info)
        statusMenu = StatusMenu(player: player, stations: stations, lists: lists, loginItem: loginItem,
                                info: info, history: history, likes: likes)
        let window = MainWindowController(player: player, stations: stations, lists: lists, info: info, history: history, likes: likes)
        statusMenu?.showWindow = { window.show() }
        mainWindow = window
    }

    /// A click on the Dock icon, while the window is closed but Skala still active, opens it again.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { mainWindow?.show() }
        return true
    }

    /// Stopping saves the position of an on-demand show; the last item goes to the history.
    func applicationWillTerminate(_ notification: Notification) {
        player.stop()
        history.flush()
    }
}
