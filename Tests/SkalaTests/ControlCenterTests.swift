import AppKit
import MediaPlayer
import Testing
@testable import Skala

/// Carries the artwork between threads in the test, as the system does.
private struct ArtworkBox: @unchecked Sendable {
    let artwork: MPMediaItemArtwork
}

struct ControlCenterTests {
    /// Regression for the crash of 2026-12-13: the system asks for the artwork on
    /// its own background queue. A main-actor closure trapped there.
    @Test func artworkHandlerWorksOnABackgroundQueue() async {
        // Made on the main thread, as the app does; asked for on a background queue, as the system does.
        let box = await MainActor.run { ArtworkBox(artwork: ControlCenter.mediaArtwork(NSImage(size: NSSize(width: 64, height: 64)))) }
        let size = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: box.artwork.image(at: CGSize(width: 32, height: 32))?.size)
            }
        }
        #expect(size != nil)
    }
}
