import Foundation
import Testing
@testable import Skala

/// Tests on synthetic pages with the same structure as Bandcamp's.
/// The live test runs only with SKALA_LIVE=1 in the environment.
struct BandcampTests {
    private func page(_ json: String) -> String {
        let escaped = json
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return #"<html><body><div id="p" data-blob=""# + escaped + #"" data-x="1"></div></body></html>"#
    }

    private let showJSON = """
        {"appData": {"show": {
          "itemId": 1032, "title": "Rosetta", "date": "04 Dec 2026 00:00:00 GMT",
          "compiledTrack": {"streamUrl": "https://bandcamp.com/stream_redirect?enc=mp3-128&track_id=1&ts=2&t=x", "duration": 7261.61},
          "tracks": [
            {"title": "Ég-anyám", "artistName": "Thy Catafalque", "timecode": 453, "artId": 22, "url": "https://t.bandcamp.com/track/b"},
            {"title": "Stave One", "artistName": "Dickensian Miser", "timecode": 0, "artId": 1380143645, "url": "https://d.bandcamp.com/track/a"}
          ]}}}
        """

    @Test func seriesURLsMatchAndOthersDoNot() throws {
        let yes = try #require(URL(string: "https://bandcamp.com/radio/the-metal-show"))
        #expect(BandcampAdapter.series(of: yes) == "the-metal-show")
        for no in ["https://bandcamp.com/radio", "https://bandcamp.com/radio/the-metal-show/1032",
                   "https://artist.bandcamp.com/album/x", "https://streams.byte.fm/live/mp3-128/"] {
            #expect(BandcampAdapter.series(of: try #require(URL(string: no))) == nil, "\(no)")
        }
        #expect(Adapters.adapter(for: yes) is BandcampAdapter)
    }

    @Test func blobIsUnescaped() throws {
        let html = #"<div data-blob="{&quot;a&quot;:&quot;Marley&#39;s &amp; &#x27;Ghost&#x27; &lt;3&quot;}"></div>"#
        let text = String(decoding: try BandcampAdapter.blob(in: html), as: UTF8.self)
        #expect(text == #"{"a":"Marley's & 'Ghost' <3"}"#)
    }

    @Test func pageWithoutBlobIsAFormatChange() {
        #expect(throws: AdapterError.pageFormatChanged("Bandcamp")) {
            try BandcampAdapter.blob(in: "<html>no data here</html>")
        }
    }

    @Test func picksTheNewestUnfinishedShow() throws {
        let json = #"{"appData": {"shows": {"items": [{"itemId": 3, "itemUrl": "/radio/s/3"}, {"itemId": 2, "itemUrl": "/radio/s/2"}, {"itemId": 1, "itemUrl": "/radio/s/1"}]}}}"#
        let items = try BandcampAdapter.decode(BandcampAdapter.SeriesPage.self, from: page(json)).appData.shows.items
        #expect(BandcampAdapter.pick(items, isFinished: { _ in false })?.itemId == 3)
        #expect(BandcampAdapter.pick(items, isFinished: { $0 == "bandcamp:3" })?.itemId == 2)
        // All heard: no pick, the channel stops (D8) instead of looping.
        #expect(BandcampAdapter.pick(items, isFinished: { _ in true }) == nil)
        // Play Again from the Start: the newest show, heard or not.
        #expect(BandcampAdapter.pick(items, fromStart: true, isFinished: { _ in true })?.itemId == 3)
    }

    @Test func allHeardEndsTheChannelOtherErrorsRetry() {
        #expect(AdapterError.allHeard.endsChannel)
        #expect(!AdapterError.pageFormatChanged("Bandcamp").endsChannel)
        #expect(AdapterError.allHeard.localizedDescription == "all heard")
    }

    @Test func showBecomesAnOnDemandPlayableWithTimeline() throws {
        let show = try BandcampAdapter.decode(BandcampAdapter.ShowPage.self, from: page(showJSON)).appData.show
        let showPage = try #require(URL(string: "https://bandcamp.com/radio/the-metal-show/1032"))
        let playable = try BandcampAdapter.playable(show, page: showPage)

        #expect(playable.mode == .onDemand(duration: 7261.61))
        #expect(playable.id == "bandcamp:1032")
        #expect(playable.title == "Rosetta, 4 Dec 2026")
        #expect(playable.page == showPage)
        #expect(playable.url.absoluteString.hasPrefix("https://bandcamp.com/stream_redirect?"))
        // Sorted by start, whatever the page order.
        #expect(playable.timeline.map(\.start) == [0, 453])
        let first = try #require(playable.timeline.first?.value)
        #expect(first == NowPlaying(kind: .track, text: "Stave One", artist: "Dickensian Miser",
                                    artwork: URL(string: "https://f4.bcbits.com/img/a1380143645_10.jpg"),
                                    link: URL(string: "https://d.bandcamp.com/track/a")))
    }

    @Test func positionFindsTheTrackAndKeepsItBetweenTracks() throws {
        let show = try BandcampAdapter.decode(BandcampAdapter.ShowPage.self, from: page(showJSON)).appData.show
        let playable = try BandcampAdapter.playable(show, page: try #require(URL(string: "https://bandcamp.com/x")))
        #expect(playable.segment(at: 0)?.value.text == "Stave One")
        #expect(playable.segment(at: 440)?.value.text == "Stave One")   // host talk after the track
        #expect(playable.segment(at: 453)?.value.text == "Ég-anyám")
        #expect(Playable(url: playable.url, mode: .live).segment(at: 10) == nil)
    }

    @Test func skipFindsTheNextTrackAndNothingAfterTheLast() throws {
        let show = try BandcampAdapter.decode(BandcampAdapter.ShowPage.self, from: page(showJSON)).appData.show
        let playable = try BandcampAdapter.playable(show, page: try #require(URL(string: "https://bandcamp.com/x")))
        #expect(playable.segment(after: 0)?.start == 453)
        // Within a second of the next start counts as already there.
        #expect(playable.segment(after: 452.5) == nil)
        #expect(playable.segment(after: 453) == nil)   // last track: Skip moves on to the next show
    }

    @Test func previousGoesToTrackStartOrTheTrackBefore() throws {
        let show = try BandcampAdapter.decode(BandcampAdapter.ShowPage.self, from: page(showJSON)).appData.show
        let playable = try BandcampAdapter.playable(show, page: try #require(URL(string: "https://bandcamp.com/x")))
        #expect(playable.restart(at: 500) == 453)   // well into the second track: its start
        #expect(playable.restart(at: 455) == 0)     // just begun: the track before
        #expect(playable.restart(at: 2) == 0)       // first track: stays at the start
    }

    @Test func atStartMeansTheFirstSecondsOfTheFirstTrack() throws {
        let show = try BandcampAdapter.decode(BandcampAdapter.ShowPage.self, from: page(showJSON)).appData.show
        let playable = try BandcampAdapter.playable(show, page: try #require(URL(string: "https://bandcamp.com/x")))
        #expect(playable.isAtStart(2))       // "previous" leaves for the item played before
        #expect(!playable.isAtStart(10))     // first track, but well into it: back to its start
        #expect(!playable.isAtStart(455))    // second track: the first track comes back
        let single = Playable(url: playable.url, mode: .onDemand(duration: 200),
                              timeline: [Segment(start: 0, value: NowPlaying(kind: .track, text: "T"))])
        #expect(single.isAtStart(1))         // a Daily album: the previous album comes back
    }

    @Test func clockFormat() {
        #expect(StatusMenu.clock(432) == "0:07:12")
        #expect(StatusMenu.clock(7261.61) == "2:01:01")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKALA_LIVE"] == "1"))
    func liveResolveOfTheMetalShow() async throws {
        let station = Station(name: "Metal", url: try #require(URL(string: "https://bandcamp.com/radio/the-metal-show")))
        let playable = try await BandcampAdapter().resolve(station)
        guard case .onDemand(let duration) = playable.mode else { Issue.record("not on demand"); return }
        #expect(duration > 600)
        #expect(!playable.timeline.isEmpty)
        var request = URLRequest(url: playable.url)
        request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try #require(response as? HTTPURLResponse)
        #expect([200, 206].contains(http.statusCode))
        #expect(http.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("audio/") == true)
        print("live:", playable.id ?? "-", playable.title ?? "-", playable.timeline.count, "tracks,", Int(duration), "s")
    }
}
