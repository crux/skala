import AppKit
import Observation
import UniformTypeIdentifiers

/// The menu bar item and its menu, built with AppKit.
///
/// SwiftUI's MenuBarExtra rebuilt the open menu at every change of the player,
/// and the position changes every second. The highlight then drifted off the
/// item under the cursor. Here the menu is built when it opens. While it is
/// open, a timer changes only the titles of the status lines in place. The menu
/// is rebuilt only when its structure changes, for example at a new track.
final class StatusMenu: NSObject, NSMenuDelegate {
    private let player: Player
    private let stations: StationList
    private let lists: ChannelLists
    private let loginItem: LoginItem
    private let info: InfoStore
    private let history: History
    private let likes: Likes
    /// Opens the media window (W2: the menu keeps the quick controls, the window adds the room).
    var showWindow: (() -> Void)?
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var statusLineItems: [NSMenuItem] = []
    private var builtStructure: Structure?
    private var refreshTimer: Timer?

    init(player: Player, stations: StationList, lists: ChannelLists, loginItem: LoginItem,
         info: InfoStore, history: History, likes: Likes) {
        self.player = player
        self.stations = stations
        self.lists = lists
        self.loginItem = loginItem
        self.info = info
        self.history = history
        self.likes = likes
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        trackIcon()
    }

    // MARK: Icon

    private func trackIcon() {
        withObservationTracking {
            let image = NSImage(systemSymbolName: player.isActive ? "radio.fill" : "radio", accessibilityDescription: "Skala")
            image?.isTemplate = true
            statusItem.button?.image = image
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackIcon() }
        }
    }

    // MARK: NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem.refresh()
        rebuild()
    }

    func menuWillOpen(_ menu: NSMenu) {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // The open menu runs the event-tracking run loop mode, so .common is needed.
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    func menuDidClose(_ menu: NSMenu) {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    // MARK: Building

    /// What decides which items the menu has. Titles of status lines are not part of it.
    private struct Structure: Equatable {
        let statusLines: Int
        let state: Player.State
        let onDemand: Bool
        let hasTitle: Bool
        let website: URL?
        let link: URL?
        let station: URL?
        let entries: [Entry]
        let lists: [URL: [Station]]
        let listProblems: [URL: String]
        let problem: String?
        let loginEnabled: Bool
        let liked: Bool
        let allHeard: Bool
        let muted: Bool
    }

    private var structure: Structure {
        Structure(
            statusLines: statusLines.count, state: player.state, onDemand: player.isOnDemand,
            hasTitle: player.title != nil, website: player.website, link: player.nowPlaying?.link,
            station: player.station?.url, entries: stations.entries, lists: lists.lists,
            listProblems: lists.problems, problem: stations.problem, loginEnabled: loginItem.isEnabled,
            liked: currentIsLiked, allHeard: player.allHeard, muted: player.isMuted)
    }

    /// The stations of the file and of the dynamic lists, for "Play" without a current station.
    private var allStations: [Station] { stations.stations + lists.allStations }

    /// Every second while open: titles in place, a rebuild only when the structure changed.
    private func refresh() {
        guard structure == builtStructure else { return rebuild() }
        for (item, line) in zip(statusLineItems, statusLines) where item.title != line {
            item.title = line
        }
    }

    private func rebuild() {
        menu.removeAllItems()
        statusLineItems = statusLines.map { line in
            let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return item
        }
        let running = player.state != .stopped
        if !running, player.allHeard {
            add("Play Again from the Start") { [weak self] in self?.player.playAgainFromStart() }
        }
        if let title = player.title, running {
            add("Copy Title", key: "c") { [weak self] in self?.copy(title) }
        }
        if running, player.sourceValue != nil {
            add(currentIsLiked ? "Unlike" : "Like", key: "l") { [weak self] in self?.toggleLike() }
        }
        if let website = player.website {
            add(Self.pageLabel(website, onDemand: player.isOnDemand), key: "o") { NSWorkspace.shared.open(website) }
        }
        if let link = player.nowPlaying?.link, running {
            add(Self.linkLabel(link)) { NSWorkspace.shared.open(link) }
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }

        addEntries(stations.entries, to: menu)
        if let problem = stations.problem {
            disabled(problem)
        } else if stations.entries.isEmpty {
            disabled("No stations")
        }
        menu.addItem(.separator())

        let play = add(playLabel) { [weak self] in
            guard let self else { return }
            self.player.toggle(in: self.allStations)
        }
        play.isEnabled = !(allStations.isEmpty && player.station == nil)
        if player.isOnDemand, running {
            add("Back 30 s") { [weak self] in self?.player.skip(by: -30) }
            add("Forward 30 s") { [weak self] in self?.player.skip(by: 30) }
            add("Skip") { [weak self] in self?.player.skipTrack() }
        }
        let mute = add("Mute") { [weak self] in self?.player.toggleMute() }
        mute.state = player.isMuted ? .on : .off
        menu.addItem(.separator())
        add("Show Window…", key: "1") { [weak self] in self?.showWindow?() }
        add("Edit Stations…") { [weak self] in self?.openStationFile() }
        let login = add("Launch at Login") { [weak self] in
            guard let self else { return }
            self.loginItem.setEnabled(!self.loginItem.isEnabled)
        }
        login.state = loginItem.isEnabled ? .on : .off
        menu.addItem(.separator())
        // The standard panel shows the version and the build, also of the dev app.
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Skala"
        add("About \(name)") {
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(nil)
        }
        add("Quit Skala", key: "q") { NSApplication.shared.terminate(nil) }

        builtStructure = structure
    }

    /// Stations as items, groups as submenus. A dynamic group shows the channels
    /// its adapter listed, or "Loading…" and then the problem until a list exists.
    private func addEntries(_ entries: [Entry], to target: NSMenu) {
        for entry in entries {
            switch entry {
            case .station(let station):
                addStation(station, to: target)
            case .group(let name, let children):
                let submenu = Self.submenu()
                addEntries(children, to: submenu)
                addSubmenu(name, submenu, holdsCurrent: children.flatMap(\.stations).contains { isCurrent($0) }, to: target)
            case .dynamic(let name, let source, _):
                let submenu = Self.submenu()
                let channels = lists.lists[source] ?? []
                if channels.isEmpty {
                    disabled(lists.problems[source] ?? "Loading…", in: submenu)
                }
                channels.forEach { addStation($0, to: submenu) }
                addSubmenu(name, submenu, holdsCurrent: channels.contains { isCurrent($0) }, to: target)
            }
        }
    }

    private func addStation(_ station: Station, to target: NSMenu) {
        let selected = isCurrent(station)
        let item = add(Self.shortened(station.name), to: target) { [weak self] in self?.select(station, selected: selected) }
        item.state = selected ? .on : .off
    }

    /// The group item shows a dash when the playing channel is inside it.
    private func addSubmenu(_ title: String, _ submenu: NSMenu, holdsCurrent: Bool, to target: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        item.state = holdsCurrent ? .mixed : .off
        target.addItem(item)
    }

    private func isCurrent(_ station: Station) -> Bool {
        player.state != .stopped && player.station?.url == station.url
    }

    private static func submenu() -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        return submenu
    }

    @discardableResult
    private func add(_ title: String, key: String = "", to target: NSMenu? = nil, action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = ActionItem(title: title, keyEquivalent: key, perform: action)
        (target ?? menu).addItem(item)
        return item
    }

    private func disabled(_ title: String, in target: NSMenu? = nil) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        (target ?? menu).addItem(item)
    }

    // MARK: Actions

    /// Clicking a playing station stops it; clicking a paused show resumes it.
    private func select(_ station: Station, selected: Bool) {
        if !selected {
            player.play(station)
        } else if player.state == .paused {
            player.resume()
        } else {
            player.stop()
        }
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

    /// Whether what plays now is liked (L1).
    private var currentIsLiked: Bool {
        likes.isLiked(player.sourceValue, played: .current(player: player, history: history), info: info)
    }

    private func toggleLike() {
        likes.toggle(player.sourceValue, played: .current(player: player, history: history), info: info)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Texts

    private var statusLines: [String] {
        Self.statusLines(
            station: player.station?.name, state: player.state, showTitle: player.showTitle,
            title: player.title, duration: player.duration, position: player.position, notice: player.notice)
    }

    private var playLabel: String {
        switch player.state {
        case .stopped: "Play"
        case .paused: "Resume"
        default: player.isOnDemand ? "Pause" : "Stop"
        }
    }

    /// Live: one line with station and title. On demand: show, track, position.
    nonisolated static func statusLines(
        station: String?, state: Player.State, showTitle: String?, title: String?,
        duration: TimeInterval?, position: TimeInterval, notice: String?
    ) -> [String] {
        guard let station else { return [] }
        switch state {
        case .stopped:
            return notice.map { [shortened("\(station) – \($0)")] } ?? []
        case .connecting where showTitle == nil:
            return [shortened("\(station) – connecting…")]
        case .retrying(let reason):
            return [shortened("\(station) – \(reason), retrying…")]
        default:
            break
        }
        guard let duration else {
            return [shortened(title.map { "\(station) – \($0)" } ?? station)]
        }
        var lines = [shortened(head(station: station, show: showTitle))]
        if let title { lines.append(shortened(title)) }
        let paused = state == .paused ? " – paused" : ""
        lines.append("\(clock(position)) of \(clock(duration))\(paused)")
        return lines
    }

    /// The station and the show, without the parts of the show title that the
    /// station name already says: "Bandcamp Daily · The Best Albums of 2026 – Album 1 of 20".
    nonisolated static func head(station: String, show: String?) -> String {
        guard let show else { return station }
        let parts = show.components(separatedBy: " · ").filter { !station.localizedCaseInsensitiveContains($0) }
        return parts.isEmpty ? station : "\(station) – \(parts.joined(separator: " · "))"
    }

    /// Open Website for a live station, Open Article for Bandcamp Daily, Open Show Page for a show.
    nonisolated static func pageLabel(_ url: URL, onDemand: Bool) -> String {
        guard onDemand else { return "Open Website" }
        return url.host()?.lowercased() == "daily.bandcamp.com" ? "Open Article" : "Open Show Page"
    }

    /// Open Album on Bandcamp or Open Track on Bandcamp, from the link's path.
    nonisolated static func linkLabel(_ url: URL) -> String {
        guard url.host()?.hasSuffix("bandcamp.com") == true else { return "Open Track Page" }
        return url.path().contains("/album/") ? "Open Album on Bandcamp" : "Open Track on Bandcamp"
    }

    /// Keeps the menu narrow when a stream sends a long title.
    nonisolated static func shortened(_ text: String) -> String {
        text.count > 70 ? text.prefix(69) + "…" : text
    }

    /// 0:07:12 for a play position or a length.
    nonisolated static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }
}

/// A menu item that runs a closure. AppKit calls the action on the main thread.
nonisolated private final class ActionItem: NSMenuItem {
    private let perform: @MainActor () -> Void

    init(title: String, keyEquivalent: String, perform: @escaping @MainActor () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() {
        let action = perform
        MainActor.assumeIsolated { action() }
    }
}
