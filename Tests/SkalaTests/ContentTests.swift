import Foundation
import Testing
@testable import Skala

/// The channel content for the window (W3): what it lists, and what a click picks.
struct ContentTests {
    private func blobPage(_ attribute: String, _ json: String) -> String {
        let escaped = json.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
        return "<html><title>The Best Albums of 2026 | Bandcamp Daily</title><body><div \(attribute)=\"\(escaped)\"></div></body></html>"
    }

    @Test func showContentIsItsTracksAsPositions() throws {
        let json = """
            {"appData": {"show": {"itemId": 1, "title": "S", "date": "04 Dec 2026 00:00:00 GMT",
              "compiledTrack": {"streamUrl": "https://bandcamp.com/stream_redirect?x=1", "duration": 900},
              "tracks": [{"title": "A", "artistName": "X", "timecode": 0}, {"title": "B", "artistName": "Y", "timecode": 300}]}}}
            """
        let show = try BandcampAdapter.decode(BandcampAdapter.ShowPage.self, from: blobPage("data-blob", json)).appData.show
        let playable = try BandcampAdapter.playable(show, page: try #require(URL(string: "https://bandcamp.com/radio/s/1")))
        #expect(playable.contents.map(\.title) == ["A", "B"])
        #expect(playable.contents.map(\.target) == [.position(0), .position(300)])
        #expect(playable.contents.last?.artist == "Y")
    }

    @Test func dailyContentIsTheArticlesAlbumsAsItems() throws {
        let players = """
            [{"title": "First", "tralbum_url": "https://a.bandcamp.com/album/first", "featured_track_number": 1,
              "tracklist": [{"track_id": 1, "track_title": "One", "artist": "A", "track_number": 1, "streaming": 1,
                             "audio_track_duration": 100, "audio_url": {"mp3-128": "https://t4.bcbits.com/s/1"}}]},
             {"title": "Second", "tralbum_url": "https://b.bandcamp.com/album/second", "featured_track_number": 1,
              "tracklist": [{"track_id": 2, "track_title": "Two", "artist": "B", "track_number": 1, "streaming": 1,
                             "audio_track_duration": 200, "audio_url": {"mp3-128": "https://t4.bcbits.com/s/2"}}]}]
            """
        let html = blobPage("data-player-infos", players)
        let entries = try DailyAdapter.entries(in: html)
        let article = try #require(URL(string: "https://daily.bandcamp.com/best-of-2026/x"))
        let playable = try DailyAdapter.playable(entries[1], of: entries, article: article, title: DailyAdapter.title(in: html))
        #expect(playable.contents.map(\.title) == ["First", "Second"])
        #expect(playable.contents.map(\.target) == [.item("bandcamp-track:1"), .item("bandcamp-track:2")])
        #expect(playable.id == "bandcamp-track:2")

        // A click picks that album, heard or not; without a click the first unheard one.
        #expect(DailyAdapter.pick(entries, preferring: "bandcamp-track:1", isFinished: { _ in true })?.track.trackId == 1)
        #expect(DailyAdapter.pick(entries, preferring: "bandcamp-track:9", isFinished: { _ in false }) == nil)
        #expect(DailyAdapter.pick(entries, preferring: nil, isFinished: { $0 == "bandcamp-track:1" })?.track.trackId == 2)
        // All heard stops the channel; Play Again from the Start takes the first album, heard or not.
        #expect(DailyAdapter.pick(entries, preferring: nil, isFinished: { _ in true }) == nil)
        #expect(DailyAdapter.pick(entries, preferring: nil, fromStart: true, isFinished: { _ in true })?.track.trackId == 1)
    }
}

/// The preview of a channel names its kind and what Play does (B2).
@MainActor
struct ChannelPreviewTests {
    @Test func thePreviewNamesTheKindOfChannel() throws {
        func kind(_ text: String) throws -> String { ChannelPreview.kind(of: try #require(URL(string: text))) }
        #expect(try kind("https://bandcamp.com/radio/the-hip-hop-show") == "Bandcamp Radio series")
        #expect(try kind("https://daily.bandcamp.com/best-of-2026/the-best-albums-of-2026") == "Bandcamp Daily article")
        #expect(try kind("https://daily.bandcamp.com/best-electronic") == "Bandcamp Daily section")
        #expect(try kind("https://streams.byte.fm/live/mp3-128/") == "Live stream · streams.byte.fm")
        #expect(ChannelPreview.note(for: try #require(URL(string: "https://bandcamp.com/radio/the-metal-show"))).hasPrefix("Play starts the newest show"))
    }
}
