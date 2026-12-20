import AppKit
import SwiftUI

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
