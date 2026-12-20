import Foundation
import Testing
@testable import Skala

/// Likes as lines in the history files (L1–L3).
@MainActor
struct LikesTests {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private let clock = Clock()
    private let folder = FileManager.default.temporaryDirectory.appending(path: "skala-likes-\(UUID().uuidString)")
    private let bytefm = URL(string: "https://streams.byte.fm/live/mp3-128/")!
    private let nova = URL(string: "https://st03.sslstream.dlf.de/dlf/03/high/aac/stream.aac")!

    private var logbook: Logbook { Logbook(directory: folder) }
    private func likes() -> Likes { Likes(logbook: logbook, now: { [clock] in clock.now }) }
    private let info = InfoStore(cacheDirectory: nil, providers: [])

    private func line(_ text: String) -> NowPlaying {
        NowPlaying(kind: .show, text: text, guess: ICYAdapter.guess(text))
    }

    @Test func aLikeIsKeptInTheHistoryFilesAndAnUnlikeTakesItBack() {
        let first = likes()
        let played = Played(station: "ByteFM", start: clock.now, stream: bytefm)
        let track = NowPlaying(kind: .track, text: "Mito Do Filme", artist: "Lau Ro")
        first.toggle(track, played: played, info: info)
        #expect(first.isLiked(track, played: played, info: info))
        #expect(likes().items.map(\.title) == ["Mito Do Filme"])
        clock.now += 60
        first.toggle(track, played: played, info: info)
        #expect(first.items.isEmpty)
        #expect(likes().items.isEmpty)
        let text = (try? String(contentsOf: logbook.file(for: clock.now), encoding: .utf8)) ?? ""
        #expect(text.split(separator: "\n").count == 2)
        #expect(text.contains("\"type\":\"like\"") && text.contains("\"type\":\"unlike\""))
    }

    @Test func theSameSongIsLikedOnEveryStationAShowOnlyOnItsOwn() {
        let likes = likes()
        likes.toggle(NowPlaying(kind: .track, text: "Party", artist: "Troye Sivan"),
                     played: Played(station: "ByteFM", start: nil, stream: bytefm), info: info)
        #expect(likes.isLiked(NowPlaying(kind: .track, text: "Party (Radio Edit)", artist: "TROYE SIVAN"),
                              played: Played(station: "Nova", start: nil, stream: nova), info: info))
        let show = NowPlaying(kind: .show, text: "Club der Nacht")
        likes.toggle(show, played: Played(station: "Nova", start: nil, stream: nova), info: info)
        #expect(likes.isLiked(show, played: Played(station: "Nova", start: nil, stream: nova), info: info))
        #expect(!likes.isLiked(show, played: Played(station: "ByteFM", start: nil, stream: bytefm), info: info))
    }

    @Test func aLikeKeepsTheTrackAsACatalogueConfirmedIt() {
        let heard = line("Serge Chaloff - Thanks For The Memory")
        let cover = URL(string: "https://example.org/600x600bb.jpg")
        info.put(Key.recording(of: heard)!, .recording(Recording(
            artist: "Serge Chaloff", title: "Thanks For The Memory", album: "Blue Serge", year: 1956, artwork: cover,
            link: URL(string: "https://music.apple.com/de/album/x/1?i=2"), catalogue: "iTunes"), until: nil))
        let item = UUID()
        let played = Played(station: "ByteFM", start: clock.now, stream: bytefm, heard: item)
        let like = Likes.snapshot(of: heard, played: played, info: info, at: clock.now + 30)
        #expect(like?.artist == "Serge Chaloff")
        #expect(like?.title == "Thanks For The Memory")
        #expect(like?.kind == "track")
        #expect(like?.album == "Blue Serge")
        #expect(like?.year == 1956)
        #expect(like?.cover == cover)
        #expect(like?.catalogue == "iTunes")
        #expect(like?.heard == item)
        #expect(like?.played == clock.now)
        #expect(like?.value.artwork == cover)
        #expect(like?.origin.stream == bytefm)
    }

    @Test func heardItemsAndLikesShareTheMonthFileWithoutMixingUp() {
        let history = History(player: nil, logbook: logbook, now: { [clock] in clock.now })
        let station = Station(name: "ByteFM", url: bytefm)
        history.record(station: station, value: line("A - One"), playing: true)
        likes().toggle(line("A - One"), played: Played(station: "ByteFM", start: clock.now, stream: bytefm), info: info)
        clock.now += 120
        history.flush()
        #expect(logbook.lines(of: clock.now).map(\.title) == ["A - One"])
        #expect(likes().items.map(\.title) == ["One"])
        #expect(likes().items.map(\.artist) == ["A"])
    }

    @Test func likeUnlikeLikeAcrossStationsEndsLiked() {
        let bandcamp = URL(string: "https://bandcamp.com/radio/the-metal-show")!
        let song = NowPlaying(kind: .track, text: "Mito Do Filme", artist: "Lau Ro")
        let first = likes()
        first.toggle(song, played: Played(station: "Bandcamp", start: nil, stream: bandcamp), info: info)
        clock.now += 60
        first.toggle(song, played: Played(station: "radioeins", start: nil, stream: nova), info: info)
        #expect(first.items.isEmpty)
        clock.now += 60
        first.toggle(line("Lau Ro - Mito Do Filme"), played: Played(station: "ByteFM", start: nil, stream: bytefm), info: info)
        let again = likes()
        #expect(again.items.count == 1)
        #expect(again.items.first?.channel == "ByteFM")
        #expect(again.isLiked(song, played: Played(station: "Bandcamp", start: nil, stream: bandcamp), info: info))
    }

    @Test func aTypoOnAnotherStationStillShowsTheLikeAndTakesItBack() {
        let likes = likes()
        let bandcamp = Played(station: "Bandcamp Daily", start: nil, stream: URL(string: "https://daily.bandcamp.com/x")!)
        likes.toggle(NowPlaying(kind: .track, text: "Sing About Me, I'm Dying of Thirst", artist: "Kendrick Lamar"), played: bandcamp, info: info)
        // ByteFM's line, without a catalogue (cover-free mode): read through its guess.
        let typo = line("Kendrick Lamar - Sing About Me, I’m Dying Thirst")
        let onByteFM = Played(station: "ByteFM", start: nil, stream: bytefm)
        #expect(likes.isLiked(typo, played: onByteFM, info: info))
        #expect(likes.isLiked(line("Chico Buarque - Desalento"), played: onByteFM, info: info) == false)
        #expect(!likes.isLiked(line("Kendrick Lamar - Sing About Me"), played: onByteFM, info: info))
        likes.toggle(typo, played: onByteFM, info: info)
        #expect(likes.items.isEmpty)
        #expect(self.likes().items.isEmpty)
    }

    @Test func aLikedLineKeepsTheReadingAndTheLineAsSent() {
        let like = Likes.snapshot(of: line("Pimf - Deutschlandfahne"), played: Played(station: "ByteFM", start: nil, stream: bytefm),
                                  info: info, at: clock.now)
        #expect(like?.artist == "Pimf")
        #expect(like?.title == "Deutschlandfahne")
        #expect(like?.source == "Pimf - Deutschlandfahne")
        let ard = Likes.snapshot(of: NowPlaying(kind: .track, text: "Party", artist: "Troye Sivan"),
                                 played: Played(station: "Nova", start: nil, stream: nova), info: info, at: clock.now)
        #expect(ard?.source == nil)
    }

    @Test func aYearOfHistoryLoadsFast() {
        let history = History(player: nil, logbook: logbook, now: { [clock] in clock.now })
        let station = Station(name: "ByteFM", url: bytefm)
        for index in 0..<22_000 {
            history.record(station: station, value: line("Artist \(index) - Track \(index)"), playing: true)
            clock.now += 31
        }
        history.flush()
        let first = likes()
        first.toggle(line("Lau Ro - Mito Do Filme"), played: Played(station: "ByteFM", start: nil, stream: bytefm), info: info)
        let started = Date()
        let loaded = likes()
        let seconds = Date().timeIntervalSince(started)
        print("likes: loaded \(loaded.items.count) from 22,000 history lines in \(String(format: "%.3f", seconds)) s")
        #expect(loaded.items.map(\.title) == ["Mito Do Filme"])
        #expect(seconds < 0.5)
    }

    @Test func anOlderItemShowsItsDateAndLinksAreNamedByTheirHost() throws {
        let old = try #require(ARDProvider.date("2026-03-01T12:54:00+0100"))
        let line = Played(station: "ByteFM", start: old).line
        #expect(line.hasPrefix("Played on ByteFM, ") && line.contains(old.formatted(date: .abbreviated, time: .omitted)))
        #expect(TrackCard.label(for: URL(string: "https://music.apple.com/de/album/x/1?i=2")!) == "Open in Apple Music")
        #expect(TrackCard.label(for: URL(string: "https://www.deezer.com/track/1")!) == "Open on Deezer")
        #expect(TrackCard.label(for: URL(string: "https://lauro.bandcamp.com/track/x")!) == "Open on Bandcamp")
        #expect(TrackCard.label(for: URL(string: "https://example.org/x")!) == "Open Page")
    }
}
