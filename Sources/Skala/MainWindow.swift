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
    private var window: NSWindow?

    init(player: Player, stations: StationList, lists: ChannelLists, info: InfoStore, history: History) {
        self.player = player
        self.stations = stations
        self.lists = lists
        self.info = info
        self.history = history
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
        let hosting = NSHostingController(rootView: MainView(player: player, stations: stations, lists: lists, info: info, history: history))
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

/// What the sidebar selects: the content of the current channel, or a group by its path.
enum SidebarItem: Hashable {
    case nowPlaying
    case group(String)
}

struct MainView: View {
    let player: Player
    let stations: StationList
    let lists: ChannelLists
    let info: InfoStore
    let history: History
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
                default:
                    ContentList(player: player, info: info, history: history)
                }
                Divider()
                NowPlayingBar(player: player, info: info, history: history, allStations: stations.stations + lists.allStations)
            }
        }
        .onChange(of: player.station?.url) { _, playing in followPlayback(to: playing) }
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

/// Now Playing, the stations, and the groups. A station plays at a click; a group shows its channels.
struct Sidebar: View {
    let player: Player
    let stations: StationList
    let lists: ChannelLists
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            Label("Now Playing", systemImage: "waveform").tag(SidebarItem.nowPlaying)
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

/// Now playing at the bottom: artwork, titles, position, controls and links.
struct NowPlayingBar: View {
    let player: Player
    let info: InfoStore
    let history: History
    let allStations: [Station]
    @State private var scrub: Double?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            artwork.frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(player.nowPlaying?.text ?? player.showTitle ?? player.station?.name ?? "Skala")
                    .font(.headline).lineLimit(1)
                if let artist = player.nowPlaying?.artist { Text(artist).foregroundStyle(.secondary).lineLimit(1) }
                if let station = player.station {
                    Text(StatusMenu.head(station: station.name, show: player.showTitle))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let duration = player.duration { progress(duration) }
                controls
                links
            }
        }
        .padding(14)
        .background(.bar)
    }

    @ViewBuilder
    private var artwork: some View {
        if let url = info.cover(of: player.nowPlaying) {
            StoreImage(info: info, url: url)
                .modifier(CatalogueMark(recording: info.recording(of: player.sourceValue)))
                .modifier(TrackCardOnClick(info: info, value: player.sourceValue, played: playing))
        } else {
            Image(nsImage: NSApp.applicationIconImage).resizable()
        }
    }

    /// The current item for the track card: since when it plays, from the history.
    private var playing: Played {
        let open = player.station.flatMap { history.heard(on: $0.url, limit: 1).first }.flatMap { $0.end == nil ? $0 : nil }
        return Played(station: player.station?.name ?? "", start: open?.start, now: true)
    }

    private func progress(_ duration: TimeInterval) -> some View {
        HStack(spacing: 8) {
            Text(StatusMenu.clock(scrub ?? player.position)).monospacedDigit()
            Slider(value: Binding(get: { scrub ?? player.position }, set: { scrub = $0 }), in: 0...max(duration, 1)) { editing in
                if !editing, let target = scrub {
                    player.scrub(to: target)
                    scrub = nil
                }
            }
            Text(StatusMenu.clock(duration)).monospacedDigit()
        }
        .font(.caption)
    }

    private var controls: some View {
        HStack(spacing: 18) {
            // A live stream has no position: ±30 s and Skip appear only on demand (4b).
            if player.isOnDemand {
                Button { player.skip(by: -30) } label: { Image(systemName: "gobackward.30") }.help("Back 30 s")
            }
            Button { player.toggle(in: allStations) } label: { Image(systemName: playSymbol).font(.title2) }
                .help(player.isActive ? (player.isOnDemand ? "Pause" : "Stop") : "Play")
            if player.isOnDemand {
                Button { player.skip(by: 30) } label: { Image(systemName: "goforward.30") }.help("Forward 30 s")
                Button { player.skipTrack() } label: { Image(systemName: "forward.end.fill") }.help("Skip")
            }
            Spacer()
            Button { player.toggleMute() } label: {
                Image(systemName: player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
            .help(player.isMuted ? "Unmute" : "Mute")
        }
        .buttonStyle(.borderless)
        .padding(.top, 2)
    }

    private var playSymbol: String {
        guard player.isActive else { return "play.fill" }
        return player.isOnDemand ? "pause.fill" : "stop.fill"
    }

    private var links: some View {
        HStack(spacing: 14) {
            if let website = player.website {
                Button(StatusMenu.pageLabel(website, onDemand: player.isOnDemand)) { NSWorkspace.shared.open(website) }
            }
            if let link = player.nowPlaying?.link, player.state != .stopped {
                Button(StatusMenu.linkLabel(link)) { NSWorkspace.shared.open(link) }
            }
            if let title = player.title, player.state != .stopped {
                Button("Copy Title") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(title, forType: .string)
                }
            }
        }
        .buttonStyle(.link)
        .font(.caption)
    }
}

/// An image from the store of facts. It posts a need while it is visible and
/// withdraws it when it goes away (A3). The window and Control Center share
/// one image cache, so a cover loads once.
struct StoreImage: View {
    let info: InfoStore
    let url: URL
    @State private var owner = UUID()

    var body: some View {
        Group {
            if let image = info.image(url) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .onAppear { info.need(.image(url), priority: .visible, owner: owner) }
        .onChange(of: url) { old, new in
            info.release(.image(old), owner: owner)
            info.need(.image(new), priority: .visible, owner: owner)
        }
        .onDisappear { info.release(.image(url), owner: owner) }
    }
}

/// For a live station: the tracks it played recently, newest first, when a
/// provider knows them (ARD). The list is a need of its own: the view posts it
/// while visible, again at each new track, and withdraws it when it goes away.
/// A station without such a provider, such as ByteFM, shows what skala heard
/// on it instead, from the history.
struct LiveTrackList: View {
    let player: Player
    let info: InfoStore
    let history: History
    let station: Station
    @State private var owner = UUID()

    private var key: Key { .recentTracks(station.url) }

    var body: some View {
        Group {
            if info.canProvide(key) {
                if let tracks = info.recentTracks(station.url), !tracks.isEmpty {
                    List {
                        Section("\(station.name) – played recently") {
                            ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                                let current = index == 0 && track.line == player.nowPlaying?.line
                                row(track, start: track.start, current: current,
                                    played: Played(station: station.name, start: track.start, now: current))
                            }
                        }
                    }
                } else {
                    placeholder("Loading the recent tracks …")
                }
            } else {
                let heard = history.heard(on: station.url)
                if let first = heard.last {
                    List {
                        Section("\(station.name) – heard since \(first.start.formatted(date: .omitted, time: .shortened))") {
                            ForEach(heard) { entry in
                                row(entry.value, start: entry.start, current: entry.end == nil,
                                    played: Played(station: entry.station, start: entry.start, end: entry.end, now: entry.end == nil))
                            }
                        }
                    }
                } else {
                    placeholder("Skala lists what it hears on this station.")
                }
            }
        }
        .onAppear(perform: ask)
        .onChange(of: player.nowPlaying) { ask() }
        .onDisappear { info.release(key, owner: owner) }
    }

    private func ask() {
        guard info.canProvide(key) else { return }
        info.need(key, priority: .visible, owner: owner)
    }

    private func placeholder(_ note: String) -> some View {
        VStack(spacing: 8) {
            Text(station.name).font(.title2)
            Text(player.title ?? "Live stream").foregroundStyle(.secondary)
            Text(note).font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// A row shows the value as a catalogue confirmed it; the cover asks with the source value.
    private func row(_ value: NowPlaying, start: Date?, current: Bool, played: Played) -> some View {
        let shown = info.confirmed(value) ?? value
        return HStack(spacing: 10) {
            Group {
                TrackCover(info: info, track: value)
                    .modifier(TrackCardOnClick(info: info, value: value, played: played))
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 1) {
                Text(shown.text).lineLimit(1).fontWeight(current ? .semibold : .regular)
                if let artist = shown.artist { Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            if current { Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint) }
            if let start {
                Text(start.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }
}

/// The cover of a track in a list: its own, else the one a catalogue found.
/// While the row is visible it posts the catalogue need, and it withdraws the
/// need when the row goes away (A3).
struct TrackCover: View {
    let info: InfoStore
    let track: NowPlaying
    @State private var owner = UUID()

    var body: some View {
        Group {
            if let url = info.cover(of: track) {
                StoreImage(info: info, url: url).modifier(CatalogueMark(recording: info.recording(of: track)))
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .onAppear { ask(track) }
        .onChange(of: track) { old, new in
            if let key = Key.recording(of: old) { info.release(key, owner: owner) }
            ask(new)
        }
        .onDisappear {
            if let key = Key.recording(of: track) { info.release(key, owner: owner) }
        }
    }

    private func ask(_ track: NowPlaying) {
        if let key = Key.recording(of: track) { info.need(key, priority: .visible, owner: owner) }
    }
}

/// A cover that a catalogue found names its source in a tooltip. A near match
/// also gets a small "≈" in its corner: it may be another recording (A8).
struct CatalogueMark: ViewModifier {
    let recording: Recording?

    func body(content: Content) -> some View {
        if let recording {
            content
                .overlay(alignment: .bottomTrailing) {
                    if !recording.isExact {
                        Text("≈")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 3)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 3))
                            .padding(2)
                    }
                }
                .help(Self.tooltip(recording))
        } else {
            content
        }
    }

    static func tooltip(_ recording: Recording) -> String {
        var text = "Cover from \(recording.catalogue): \(recording.artist) – \(recording.title)"
        if let album = recording.album { text += " · \(album)" }
        if !recording.isExact { text += " · match \(Int((recording.match * 100).rounded())) %" }
        return text
    }
}

/// Where and when an item played, for the track card.
struct Played: Equatable {
    let station: String
    let start: Date?
    var end: Date? = nil
    /// True while it plays.
    var now = false

    var line: String {
        let time = start?.formatted(date: .omitted, time: .shortened)
        if now { return time.map { "Playing on \(station) since \($0)" } ?? "Playing on \(station)" }
        guard let time else { return "On \(station)" }
        if let start, let end {
            let minutes = max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
            return "Heard on \(station), \(time), for \(minutes) min"
        }
        return "Played on \(station), \(time)"
    }
}

/// A click on a cover opens the track card (T1). A double click opens the
/// item's own page straight away, without the card (T4).
struct TrackCardOnClick: ViewModifier {
    let info: InfoStore
    let value: NowPlaying?
    let played: Played
    @State private var shown = false

    func body(content: Content) -> some View {
        if let value {
            content
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    if let page = TrackCard.page(of: value, info: info) { NSWorkspace.shared.open(page.url) }
                }
                .onTapGesture { shown = true }
                .popover(isPresented: $shown, arrowEdge: .trailing) {
                    TrackCard(info: info, value: value, played: played) { shown = false }
                }
        } else {
            content
        }
    }
}

/// The track card (T1–T3): the cover large, title and artist as heard, album
/// and year, where and when it played, where the cover comes from, and the
/// links. The listener can reject a catalogue's match here.
struct TrackCard: View {
    let info: InfoStore
    /// As the source gave it; the card shows it as a catalogue confirmed it.
    let value: NowPlaying
    let played: Played
    let close: () -> Void

    var body: some View {
        let shown = info.confirmed(value) ?? value
        let recording = info.recording(of: value)
        VStack(alignment: .leading, spacing: 5) {
            Group {
                if let url = info.cover(of: value) {
                    StoreImage(info: info, url: url)
                } else {
                    Image(nsImage: NSApp.applicationIconImage).resizable()
                }
            }
            .frame(width: 260, height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(.bottom, 4)
            Text(shown.text).font(.headline).lineLimit(2)
            if let artist = shown.artist { Text(artist).foregroundStyle(.secondary).lineLimit(1) }
            if let album = recording?.album {
                Text(([album] + [recording?.year.map(String.init)].compactMap { $0 }).joined(separator: " · "))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Text(played.line).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            if let recording {
                Text(Self.source(recording)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 14) {
                if let page = Self.page(of: value, info: info) {
                    Button(page.label) { open(page.url) }
                }
                if let search = Self.bandcampSearch(value, shown: shown) {
                    Button("Search on Bandcamp") { open(search) }
                }
            }
            .buttonStyle(.link)
            .padding(.top, 6)
            HStack(spacing: 14) {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(shown.line, forType: .string)
                    close()
                }
                .buttonStyle(.link)
                Spacer()
                if recording != nil {
                    Button("Not this track") {
                        info.reject(value)
                        close()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("The cover belongs to another recording. Skala forgets it and shows none.")
                }
            }
        }
        .font(.callout)
        .padding(14)
        .frame(width: 288)
    }

    private func open(_ url: URL) {
        NSWorkspace.shared.open(url)
        close()
    }

    /// The item's own page: a Bandcamp track, else the catalogue's page.
    static func page(of value: NowPlaying, info: InfoStore) -> (label: String, url: URL)? {
        if let link = value.link {
            return (link.host()?.contains("bandcamp") == true ? "Open on Bandcamp" : "Open Page", link)
        }
        guard let recording = info.recording(of: value), let link = recording.link else { return nil }
        let label = switch recording.catalogue {
        case "iTunes": "Open in Apple Music"
        default: "Open on \(recording.catalogue)"
        }
        return (label, link)
    }

    /// A Bandcamp search for the track, also for a title line that no catalogue knows.
    static func bandcampSearch(_ value: NowPlaying, shown: NowPlaying) -> URL? {
        guard let artist = shown.artist ?? value.guess?.artist else { return nil }
        let title = shown.artist == nil ? value.guess?.title ?? shown.text : shown.text
        var components = URLComponents(string: "https://bandcamp.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: "\(artist) \(Match.searchTitle(title))"),
                                  URLQueryItem(name: "item_type", value: "t")]
        return components?.url
    }

    /// Where the cover comes from; a near match also names the catalogue's title and the score.
    static func source(_ recording: Recording) -> String {
        if recording.isExact { return "Cover from \(recording.catalogue)" }
        return "≈ Cover from \(recording.catalogue): “\(recording.title)” by \(recording.artist), match \(Int((recording.match * 100).rounded())) %"
    }
}
