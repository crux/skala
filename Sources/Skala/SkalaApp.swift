import SwiftUI

@main
struct SkalaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var app

    var body: some Scene {
        MenuBarExtra {
            MenuContent(stations: app.stations, player: app.player, loginItem: app.loginItem)
        } label: {
            MenuLabel(player: app.player)
        }
        .menuBarExtraStyle(.menu)
    }
}

/// Owns the model from launch on. SwiftUI builds the menu content only when
/// the menu opens, but the media keys must work before that.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let stations = StationList()
    let player = Player()
    let loginItem = LoginItem()
    private var controlCenter: ControlCenter?

    func applicationDidFinishLaunching(_ notification: Notification) {
        stations.onReload = { [player] in player.adopt($0) }
        stations.start()
        controlCenter = ControlCenter(player: player, stations: stations)
    }

    /// Stopping saves the position of an on-demand show.
    func applicationWillTerminate(_ notification: Notification) {
        player.stop()
    }
}
