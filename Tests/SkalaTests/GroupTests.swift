import Foundation
import Testing
@testable import Skala

/// Groups in the station file and the dynamic lists (build step 3).
/// The live test runs only with SKALA_LIVE=1 in the environment.
struct GroupTests {
    private let file = """
        {"stations": [
          {"name": "ByteFM", "url": "https://streams.byte.fm/live/mp3-128/"},
          {"group": "ARD", "stations": [
            {"name": "radioeins", "url": "https://dispatcher.rndfnk.com/rbb/radioeins/live/mp3/128/stream.mp3"},
            {"group": "DLF", "stations": [{"name": "Nova", "url": "https://st03.sslstream.dlf.de/dlf/03/high/aac/stream.aac"}]}
          ]},
          {"group": "Bandcamp", "stations": [
            {"group": "Radio", "source": "https://bandcamp.com/radio"},
            {"group": "Daily", "source": "https://daily.bandcamp.com", "exclude": ["album-of-the-day"]}
          ]}
        ]}
        """

    @Test func fileWithStaticAndDynamicGroups() throws {
        let entries = try StationFile.decode(Data(file.utf8))
        #expect(entries.count == 3)
        #expect(entries.flatMap(\.stations).map(\.name) == ["ByteFM", "radioeins", "Nova"])
        let sources = entries.flatMap(\.sources)
        #expect(sources.map(\.url.absoluteString) == ["https://bandcamp.com/radio", "https://daily.bandcamp.com"])
        #expect(sources[1].exclude == ["album-of-the-day"])
        guard case .group(let name, let children) = entries[1] else { Issue.record("no group"); return }
        #expect(name == "ARD")
        #expect(children.count == 2)
    }

    @Test func staticGroupWithoutStationsIsAnError() {
        #expect(throws: DecodingError.self) {
            try StationFile.decode(Data(#"{"stations": [{"group": "Empty"}]}"#.utf8))
        }
    }

    @Test func listersForTheTwoSources() throws {
        #expect(Adapters.lister(for: try #require(URL(string: "https://bandcamp.com/radio"))) is BandcampAdapter)
        #expect(Adapters.lister(for: try #require(URL(string: "https://daily.bandcamp.com"))) is DailyAdapter)
        #expect(Adapters.lister(for: try #require(URL(string: "https://bandcamp.com/radio/the-metal-show"))) == nil)
        #expect(Adapters.lister(for: try #require(URL(string: "https://daily.bandcamp.com/best-jazz"))) == nil)
    }

    @Test func radioSeriesBecomeChannels() {
        let series = [BandcampAdapter.RadioPage.Series(title: "The Hip Hop Show", slug: "the-hip-hop-show"),
                      BandcampAdapter.RadioPage.Series(title: "The Metal Show", slug: "the-metal-show")]
        let channels = BandcampAdapter.channels(series, exclude: ["the-metal-show"])
        #expect(channels.map(\.name) == ["The Hip Hop Show"])
        #expect(channels.first?.url.absoluteString == "https://bandcamp.com/radio/the-hip-hop-show")
    }

    @Test func feedItemsBecomeArticleChannels() {
        let xml = """
            <rss><channel><title>Bandcamp Daily</title>
            <item><title><![CDATA[Other Notable Albums of 2026]]></title>
              <link>https://daily.bandcamp.com/best-of-2026/other-notable-albums-of-2026</link></item>
            <item><title>Justice, &#8220;Grand Theft Auto VI&#8221;</title>
              <link>https://daily.bandcamp.com/album-of-the-day/justice-review</link></item>
            <item><title>On &#8220;All Ages,&#8221; Lorenzo Senni</title>
              <link>https://daily.bandcamp.com/features/lorenzo-senni-persona-interview</link></item>
            <item><title>Elsewhere</title><link>https://example.com/x/y</link></item>
            </channel></rss>
            """
        let channels = DailyAdapter.feedChannels(in: xml, exclude: ["album-of-the-day"])
        #expect(channels.map(\.name) == ["Other Notable Albums of 2026", "On \u{201C}All Ages,\u{201D} Lorenzo Senni"])
        #expect(channels.first?.url.absoluteString == "https://daily.bandcamp.com/best-of-2026/other-notable-albums-of-2026")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKALA_LIVE"] == "1"))
    func liveListsOfRadioAndDaily() async throws {
        let radio = try await BandcampAdapter().channels(in: try #require(URL(string: "https://bandcamp.com/radio")), exclude: [])
        #expect(radio.contains { $0.name == "The Metal Show" })
        let daily = try await DailyAdapter().channels(in: try #require(URL(string: "https://daily.bandcamp.com")),
                                                      exclude: ["album-of-the-day"])
        #expect(!daily.isEmpty)
        #expect(!daily.contains { $0.url.path().hasPrefix("/album-of-the-day/") })
        print("live: radio", radio.map(\.name))
        print("live: daily", daily.count, "articles, newest:", daily.prefix(3).map(\.name))
    }
}
