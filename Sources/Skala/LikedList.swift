import AppKit
import SwiftUI

/// The likes, newest first (L1–L3). A click on a cover opens the track card;
/// the heart at the end of a row takes the like back.
struct LikedList: View {
    let info: InfoStore
    let likes: Likes

    var body: some View {
        if likes.items.isEmpty {
            VStack(spacing: 8) {
                Text("Liked").font(.title2)
                Text("Nothing liked yet.").foregroundStyle(.secondary)
                Text("The heart in the bar, Like in the track card, or Like (⌘L) in the menu keeps what plays.")
                    .font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                Section("Liked") {
                    ForEach(likes.items) { like in row(like) }
                }
            }
        }
    }

    private func row(_ like: Like) -> some View {
        HStack(spacing: 10) {
            Group {
                if let cover = like.cover {
                    StoreImage(info: info, url: cover)
                } else {
                    Color.secondary.opacity(0.15)
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .modifier(TrackCardOnClick(info: info, value: like.value, played: like.origin, like: like))
            VStack(alignment: .leading, spacing: 1) {
                Text(like.title).lineLimit(1)
                Text([like.artist, like.channel].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text((like.played ?? like.at).formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            Button {
                likes.unlike([like])
            } label: {
                Image(systemName: "heart.fill").foregroundStyle(.tint)
            }
            .buttonStyle(.borderless)
            .help("Take the like back")
        }
        .padding(.vertical, 2)
    }
}
