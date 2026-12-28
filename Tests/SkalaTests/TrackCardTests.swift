import Foundation
import Testing
@testable import Skala

/// What the track card shows and offers, and "Not this track" (T1–T4).
@MainActor
struct TrackCardTests {
    private let lamar = NowPlaying(kind: .show, text: "Kendrick Lamar - Sing About Me, I’m Dying Thirst",
                                   guess: ICYAdapter.guess("Kendrick Lamar - Sing About Me, I’m Dying Thirst"))
    private let found = Recording(artist: "Kendrick Lamar", title: "Sing About Me, I'm Dying of Thirst",
                                  album: "good kid, m.A.A.d city (Deluxe Version)", year: 2012,
                                  artwork: URL(string: "https://example.org/600x600bb.jpg"),
                                  link: URL(string: "https://music.apple.com/de/album/x/1?i=2"), catalogue: "iTunes", score: 0.906)

    private func store(cache: URL? = nil) -> InfoStore {
        InfoStore(cacheDirectory: cache, providers: [])
    }

    @Test func theLineSaysWhereAndWhenItPlayed() throws {
        // Today: the line shows the time only (an older date also shows the day; see LikesTests).
        let start = try #require(Calendar.current.date(bySettingHour: 0, minute: 54, second: 0, of: Date()))
        let time = start.formatted(date: .omitted, time: .shortened)
        #expect(Played(station: "ByteFM", start: start, now: true).line == "Playing on ByteFM since \(time)")
        #expect(Played(station: "ByteFM", start: start, end: start.addingTimeInterval(720)).line == "Heard on ByteFM, \(time), for 12 min")
        #expect(Played(station: "radioeins", start: start).line == "Played on radioeins, \(time)")
    }

    @Test func theOwnPageComesFirstThenTheCataloguesPage() {
        let info = store()
        let bandcamp = NowPlaying(kind: .track, text: "Witch Doctor", artist: "Erykah Badu",
                                  artwork: URL(string: "https://f4.bcbits.com/img/a1_10.jpg"),
                                  link: URL(string: "https://erykahbadu.bandcamp.com/track/witch-doctor"))
        #expect(TrackCard.page(of: bandcamp, info: info)?.label == "Open on Bandcamp")
        #expect(TrackCard.page(of: lamar, info: info) == nil)
        info.put(Key.recording(of: lamar)!, .recording(found, until: nil))
        #expect(TrackCard.page(of: lamar, info: info)?.label == "Open in Apple Music")
        #expect(TrackCard.page(of: lamar, info: info)?.url == found.link)
    }

    @Test func aBandcampSearchWorksAlsoForALineNoCatalogueKnows() {
        let url = TrackCard.bandcampSearch(lamar, shown: lamar)?.absoluteString ?? ""
        #expect(url.hasPrefix("https://bandcamp.com/search?q=Kendrick%20Lamar%20Sing%20About%20Me"))
        #expect(url.hasSuffix("&item_type=t"))
        #expect(TrackCard.bandcampSearch(NowPlaying(kind: .show, text: "Frei-Talk"), shown: NowPlaying(kind: .show, text: "Frei-Talk")) == nil)
    }

    @Test func aNearMatchNamesTheCataloguesTitleAndScore() {
        #expect(TrackCard.source(found) == "≈ Cover from iTunes: “Sing About Me, I'm Dying of Thirst” by Kendrick Lamar, match 91 %")
        var exact = found
        exact.score = nil
        #expect(TrackCard.source(exact) == "Cover from iTunes")
    }

    @Test func notThisTrackRemovesTheCoverForGoodAlsoAfterARestart() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "skala-card-\(UUID().uuidString)")
        let first = store(cache: folder)
        let key = Key.recording(of: lamar)!
        first.put(key, .recording(found, until: nil))
        #expect(first.cover(of: lamar) == found.artwork)
        first.reject(lamar)
        #expect(first.cover(of: lamar) == nil)
        #expect(first.confirmed(lamar) == lamar)
        let second = store(cache: folder)
        second.now = { Date().addingTimeInterval(365 * 24 * 3600) }
        #expect(second.isFresh(key))
        #expect(second.cover(of: lamar) == nil)
    }
}
