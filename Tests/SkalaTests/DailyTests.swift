import Foundation
import Testing
@testable import Skala

/// Tests on synthetic pages with the same structure as Bandcamp Daily's.
/// The live test runs only with SKALA_LIVE=1 in the environment.
struct DailyTests {
    private func article(title: String, players: String) -> String {
        let escaped = players.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
        return "<html><head><title>\n    \(title) | Bandcamp Daily\n</title></head>"
            + #"<body><div data-player-infos=""# + escaped + #""></div></body></html>"#
    }

    private let players = """
        [
          {"title": "Automatic", "tralbum_url": "https://mali.bandcamp.com/album/automatic", "art_id": 7, "featured_track_number": 2,
           "tracklist": [
             {"track_id": 11, "track_title": "Intro", "artist": "Mali Obomsawin", "track_number": 1, "streaming": 1,
              "audio_track_duration": 60, "audio_url": {"mp3-128": "https://t4.bcbits.com/stream/a/mp3-128/11"}},
             {"track_id": 12, "track_title": "Automatic", "artist": "Mali Obomsawin", "track_number": 2, "streaming": 1,
              "audio_track_duration": 286, "audio_url": {"mp3-128": "https://t4.bcbits.com/stream/a/mp3-128/12"}}]},
          {"title": "Locked", "tralbum_url": "https://x.bandcamp.com/album/locked", "featured_track_number": 1,
           "tracklist": [{"track_id": 21, "track_title": "No", "track_number": 1, "streaming": 0, "audio_track_duration": 100}]},
          {"title": "Single", "tralbum_url": "https://y.bandcamp.com/track/single",
           "tracklist": [{"track_id": 31, "track_title": "Single", "artist": "Y", "streaming": 1, "art_id": 9,
                          "audio_track_duration": 200, "audio_url": {"mp3-128": "https://t4.bcbits.com/stream/b/mp3-128/31"}}]}
        ]
        """

    @Test func urlForms() throws {
        func form(_ s: String) throws -> DailyAdapter.Form? { DailyAdapter.form(of: try #require(URL(string: s))) }
        #expect(try form("https://daily.bandcamp.com/best-electronic") == .section("best-electronic"))
        #expect(try form("https://daily.bandcamp.com/best-of-2026/the-best-albums-of-2026") == .article(section: "best-of-2026", slug: "the-best-albums-of-2026"))
        #expect(try form("https://daily.bandcamp.com/") == nil)
        #expect(try form("https://bandcamp.com/radio/the-metal-show") == nil)
        #expect(Adapters.adapter(for: try #require(URL(string: "https://daily.bandcamp.com/best-country"))) is DailyAdapter)
    }

    @Test func sectionLinksInPageOrderWithoutRepeatsOrOtherSections() throws {
        let html = #"""
            <a href="/best-jazz/june-2026">x</a><a href="https://daily.bandcamp.com/best-jazz/may-2026">y</a>
            <a href="/best-jazz/june-2026">again</a><a href="/features/an-interview">other</a><a href="/best-jazz/page/2">no</a>
            """#
        let links = DailyAdapter.articleLinks(in: html, section: "best-jazz").map(\.absoluteString)
        #expect(links == ["https://daily.bandcamp.com/best-jazz/june-2026", "https://daily.bandcamp.com/best-jazz/may-2026"])
    }

    @Test func samplerTakesTheEditorsPickAndSkipsAlbumsThatDoNotStream() throws {
        let entries = try DailyAdapter.entries(in: article(title: "T", players: players))
        #expect(entries.map(\.track.trackId) == [12, 31])
        #expect(entries.map(\.index) == [1, 3])
        #expect(entries.allSatisfy { $0.count == 3 })
    }

    @Test func entryBecomesAnOnDemandTrack() throws {
        let html = article(title: "The Best Jazz on Bandcamp, November 2026", players: players)
        let entry = try #require(try DailyAdapter.entries(in: html).first)
        let page = try #require(URL(string: "https://daily.bandcamp.com/best-jazz/the-best-jazz-on-bandcamp-november-2026"))
        let playable = try DailyAdapter.playable(entry, of: try DailyAdapter.entries(in: html), article: page, title: DailyAdapter.title(in: html))
        #expect(playable.mode == .onDemand(duration: 286))
        #expect(playable.id == "bandcamp-track:12")
        #expect(playable.title == "November 2026 · Album 1 of 3")
        #expect(playable.page == page)
        let value = try #require(playable.timeline.first?.value)
        #expect(value.line == "Mali Obomsawin – Automatic")
        #expect(value.link?.absoluteString == "https://mali.bandcamp.com/album/automatic")
        #expect(value.artwork?.absoluteString == "https://f4.bcbits.com/img/a7_10.jpg")
        // One segment: Skip moves on to the next album.
        #expect(playable.segment(after: 0) == nil)
    }

    @Test func titlesAreCompactedOnlyForMonthlyColumns() {
        #expect(DailyAdapter.compact("The Best Hip-Hop on Bandcamp, November 2026") == "November 2026")
        #expect(DailyAdapter.compact("The Best Electronic Music on Bandcamp: October 2026") == "October 2026")
        #expect(DailyAdapter.compact("The Best Albums of 2026") == "The Best Albums of 2026")
    }

    @Test func articleWithoutPlayersHasNothingToPlay() throws {
        // An announcement such as "This Friday is Bandcamp Friday" has no players.
        #expect(try DailyAdapter.entries(in: "<html><title>x</title></html>").isEmpty)
    }

    @Test func unreadablePlayerDataIsAFormatChange() {
        #expect(throws: AdapterError.pageFormatChanged("Bandcamp Daily")) {
            try DailyAdapter.entries(in: #"<div data-player-infos="{not json"></div>"#)
        }
    }

    @Test func menuLabels() throws {
        #expect(StatusMenu.pageLabel(try #require(URL(string: "https://daily.bandcamp.com/best-jazz/x")), onDemand: true) == "Open Article")
        #expect(StatusMenu.pageLabel(try #require(URL(string: "https://bandcamp.com/radio/s/1")), onDemand: true) == "Open Show Page")
        #expect(StatusMenu.pageLabel(try #require(URL(string: "https://www.radioeins.de")), onDemand: false) == "Open Website")
        #expect(StatusMenu.linkLabel(try #require(URL(string: "https://a.bandcamp.com/album/x"))) == "Open Album on Bandcamp")
        #expect(StatusMenu.linkLabel(try #require(URL(string: "https://a.bandcamp.com/track/x"))) == "Open Track on Bandcamp")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKALA_LIVE"] == "1"))
    func liveResolveOfEveryChosenGenre() async throws {
        for section in ["best-electronic", "best-hip-hop", "best-experimental", "best-country"] {
            let station = Station(name: section, url: try #require(URL(string: "https://daily.bandcamp.com/\(section)")))
            let playable = try await DailyAdapter().resolve(station)
            var request = URLRequest(url: playable.url)
            request.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
            let (_, response) = try await URLSession.shared.data(for: request)
            let http = try #require(response as? HTTPURLResponse)
            #expect([200, 206].contains(http.statusCode), "\(section)")
            #expect(http.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("audio/") == true, "\(section)")
            print("live:", section, "|", playable.title ?? "-", "|", playable.timeline.first?.value.line ?? "-")
        }
    }
}
