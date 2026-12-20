import AppKit
import SwiftUI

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
    @Environment(Likes.self) private var likes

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
                                    played: Played(station: station.name, start: track.start, now: current, stream: station.url))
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
                                    played: Played(station: entry.station, start: entry.start, end: entry.end, now: entry.end == nil,
                                                   stream: entry.stream, heard: entry.id, page: entry.page, position: entry.position))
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
            if likes.isLiked(value, played: played, info: info) {
                Image(systemName: "heart.fill").font(.caption).foregroundStyle(.tint).help("Liked")
            }
            if current { Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint) }
            if let start {
                Text(start.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }
}
