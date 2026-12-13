import Foundation
import Testing
@testable import Skala

/// The texts of the menu's status lines, without AppKit.
struct MenuTextTests {
    @Test func headDropsWhatTheStationNameAlreadySays() {
        // The duplicate from Dirk's screenshot of 2026-12-13.
        #expect(StatusMenu.head(station: "Bandcamp Daily · The Best Albums of 2026",
                                show: "The Best Albums of 2026 · Album 1 of 20")
                == "Bandcamp Daily · The Best Albums of 2026 – Album 1 of 20")
        #expect(StatusMenu.head(station: "Bandcamp · The Metal Show", show: "Rosetta, 4 Dec 2026")
                == "Bandcamp · The Metal Show – Rosetta, 4 Dec 2026")
        #expect(StatusMenu.head(station: "Radio X", show: nil) == "Radio X")
    }

    @Test func liveStationHasOneLine() {
        let lines = StatusMenu.statusLines(station: "Deutschlandfunk Nova", state: .playing, showTitle: nil,
                                           title: "Remi Wolf – Champagne", duration: nil, position: 0, notice: nil)
        #expect(lines == ["Deutschlandfunk Nova – Remi Wolf – Champagne"])
    }

    @Test func onDemandHasShowTrackAndPosition() {
        let lines = StatusMenu.statusLines(station: "Bandcamp · The Metal Show", state: .paused,
                                           showTitle: "Rosetta, 4 Dec 2026", title: "Dickensian Miser – Stave One",
                                           duration: 7261, position: 432, notice: nil)
        #expect(lines == ["Bandcamp · The Metal Show – Rosetta, 4 Dec 2026", "Dickensian Miser – Stave One",
                          "0:07:12 of 2:01:01 – paused"])
    }

    @Test func stoppedShowsOnlyANotice() {
        #expect(StatusMenu.statusLines(station: "S", state: .stopped, showTitle: nil, title: nil,
                                       duration: nil, position: 0, notice: nil).isEmpty)
        #expect(StatusMenu.statusLines(station: "S", state: .stopped, showTitle: nil, title: nil,
                                       duration: nil, position: 0, notice: "all heard") == ["S – all heard"])
    }

    @Test func retryingShowsTheReason() {
        #expect(StatusMenu.statusLines(station: "S", state: .retrying("stream ended"), showTitle: nil, title: nil,
                                       duration: nil, position: 0, notice: nil) == ["S – stream ended, retrying…"])
    }
}
