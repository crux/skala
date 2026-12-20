import AppKit
import SwiftUI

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
