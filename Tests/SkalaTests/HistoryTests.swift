import Foundation
import Testing
@testable import Skala

/// The history of what played, without a player: record() gets the values
/// that the Player would give.
@MainActor
struct HistoryTests {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private let clock = Clock()
    private let bytefm = Station(name: "ByteFM", url: URL(string: "https://streams.byte.fm/live/mp3-128/")!)
    private let nova = Station(name: "Deutschlandfunk Nova", url: URL(string: "https://st03.sslstream.dlf.de/dlf/03/high/aac/stream.aac")!)

    private func history() -> History {
        let clock = clock
        return History(player: nil, now: { clock.now })
    }

    private func line(_ text: String) -> NowPlaying {
        NowPlaying(kind: .show, text: text, guess: ICYAdapter.guess(text))
    }

    @Test func aNewValueClosesTheOneBeforeAndTheSameValueChangesNothing() {
        let history = history()
        history.record(station: bytefm, value: line("Serge Chaloff - Thanks For The Memory"), playing: true)
        clock.now += 200
        history.record(station: bytefm, value: line("Serge Chaloff - Thanks For The Memory"), playing: true)
        #expect(history.entries.count == 1)
        history.record(station: bytefm, value: line("Pimf - Deutschlandfahne"), playing: true)
        #expect(history.entries.map(\.value.text) == ["Serge Chaloff - Thanks For The Memory", "Pimf - Deutschlandfahne"])
        #expect(history.entries[0].end == clock.now)
        #expect(history.entries[1].end == nil)
    }

    @Test func stopClosesTheEntryAndPlayingOnContinuesIt() {
        let history = history()
        history.record(station: bytefm, value: line("Pimf - Deutschlandfahne"), playing: true)
        clock.now += 60
        history.record(station: bytefm, value: line("Pimf - Deutschlandfahne"), playing: false)
        #expect(history.entries.last?.end == clock.now)
        history.record(station: bytefm, value: line("Pimf - Deutschlandfahne"), playing: true)
        #expect(history.entries.count == 1)
        #expect(history.entries.last?.end == nil)
    }

    @Test func eachStationHasItsOwnListNewestFirst() {
        let history = history()
        history.record(station: bytefm, value: line("A - One"), playing: true)
        history.record(station: nova, value: NowPlaying(kind: .track, text: "Party", artist: "Troye Sivan"), playing: true)
        history.record(station: bytefm, value: line("B - Two"), playing: true)
        #expect(history.heard(on: bytefm.url).map(\.value.text) == ["B - Two", "A - One"])
        #expect(history.heard(on: nova.url).map(\.value.line) == ["Troye Sivan – Party"])
        #expect(history.heard(on: bytefm.url, limit: 1).map(\.value.text) == ["B - Two"])
    }

    @Test func memoryKeepsTheNewestEntries() {
        let history = history()
        for index in 0..<(History.limit + 20) {
            history.record(station: bytefm, value: line("Artist - Track \(index)"), playing: true)
        }
        #expect(history.entries.count == History.limit)
        #expect(history.entries.first?.value.text == "Artist - Track 20")
    }

    // MARK: Logbook

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "skala-history-\(UUID().uuidString)")
    }

    @Test func finishedItemsGoToTheMonthFileShortOnesDoNot() {
        let logbook = Logbook(directory: folder())
        let history = History(player: nil, logbook: logbook, now: { [clock] in clock.now })
        history.record(station: bytefm, value: line("A - One"), playing: true)
        clock.now += 200
        history.record(station: bytefm, value: line("ByteFM - Jingle"), playing: true)
        clock.now += 10
        history.record(station: bytefm, value: line("B - Two"), playing: true)
        clock.now += 180
        #expect(logbook.lines(of: clock.now).map(\.title) == ["A - One"])
        history.flush()
        let lines = logbook.lines(of: clock.now)
        #expect(lines.map(\.title) == ["A - One", "B - Two"])
        #expect(lines.last?.end.timeIntervalSince(lines.last!.start) == 180)
        #expect(lines.first?.channel == "ByteFM")
        #expect(logbook.file(for: clock.now).lastPathComponent.hasSuffix(".jsonl"))
        history.flush()
        #expect(logbook.lines(of: clock.now).count == 2)
    }

    @Test func aShortPauseContinuesTheItemALongOneStartsANewOne() {
        let logbook = Logbook(directory: folder())
        let history = History(player: nil, logbook: logbook, now: { [clock] in clock.now })
        history.record(station: bytefm, value: line("A - One"), playing: true)
        clock.now += 100
        history.record(station: bytefm, value: line("A - One"), playing: false)
        clock.now += 120
        history.record(station: bytefm, value: line("A - One"), playing: true)
        #expect(history.entries.count == 1)
        clock.now += 60
        history.record(station: bytefm, value: line("A - One"), playing: false)
        clock.now += History.resumeWithin + 1
        history.record(station: bytefm, value: line("A - One"), playing: true)
        #expect(history.entries.count == 2)
        #expect(logbook.lines(of: clock.now).count == 1)
    }

    @Test func aConfirmedTrackIsWrittenWithAlbumCoverAndTheLineAsSent() {
        let logbook = Logbook(directory: folder())
        let store = InfoStore(cacheDirectory: nil, providers: [])
        let cover = URL(string: "https://example.org/600x600bb.jpg")
        store.put(.recording(artist: "Serge Chaloff", title: "Thanks For The Memory"),
                  .recording(Recording(artist: "Serge Chaloff", title: "Thanks For The Memory", album: "Blue Serge", year: 1956,
                                       artwork: cover, link: URL(string: "https://music.apple.com/x"), catalogue: "iTunes"), until: nil))
        let history = History(player: nil, info: store, logbook: logbook, now: { [clock] in clock.now })
        history.record(station: bytefm, value: line("Serge Chaloff - Thanks For The Memory"), playing: true)
        clock.now += 240
        history.flush()
        let written = logbook.lines(of: clock.now).first
        #expect(written?.kind == "track")
        #expect(written?.artist == "Serge Chaloff")
        #expect(written?.title == "Thanks For The Memory")
        #expect(written?.album == "Blue Serge")
        #expect(written?.year == 1956)
        #expect(written?.cover == cover)
        #expect(written?.catalogue == "iTunes")
        #expect(written?.source == "Serge Chaloff - Thanks For The Memory")
        let text = (try? String(contentsOf: logbook.file(for: clock.now), encoding: .utf8)) ?? ""
        #expect(text.contains("\"cover\":\"https://example.org/600x600bb.jpg\""))
        #expect(!text.contains("\"page\""))
    }

    @Test func anOnDemandItemKeepsItsPageAndPosition() {
        let logbook = Logbook(directory: folder())
        let history = History(player: nil, logbook: logbook, now: { [clock] in clock.now })
        let show = Station(name: "The Metal Show", url: URL(string: "https://bandcamp.com/radio/the-metal-show")!)
        let page = URL(string: "https://bandcamp.com/radio?show=1234")
        history.record(station: show, value: NowPlaying(kind: .track, text: "Stave One", artist: "Dickensian Miser"),
                       playing: true, page: page, position: 432)
        clock.now += 300
        history.flush()
        #expect(logbook.lines(of: clock.now).first?.page == page)
        #expect(logbook.lines(of: clock.now).first?.position == 432)
    }

    @Test func aConfirmedGuessShowsAsTrackWithCover() {
        let store = InfoStore(cacheDirectory: nil, providers: [])
        let heard = line("Serge Chaloff - Thanks For The Memory")
        #expect(store.confirmed(heard) == heard)
        let cover = URL(string: "https://example.org/600x600bb.jpg")
        store.put(.recording(artist: "Serge Chaloff", title: "Thanks For The Memory"),
                  .recording(Recording(artist: "Serge Chaloff", title: "Thanks For The Memory", album: "Blue Serge", artwork: cover, catalogue: "iTunes"), until: nil))
        #expect(store.confirmed(heard) == NowPlaying(kind: .track, text: "Thanks For The Memory", artist: "Serge Chaloff", artwork: cover))
    }
}
