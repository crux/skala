import Foundation
import Testing
@testable import Skala

struct AdapterTests {
    private func station(ignoring: [String] = [], website: URL? = nil) throws -> Station {
        Station(name: "R", url: try #require(URL(string: "https://r.example/stream")),
                ignoreTitles: ignoring, website: website)
    }

    private func response(_ headers: [String: String]) throws -> HTTPURLResponse {
        let url = try #require(URL(string: "https://r.example/stream"))
        return try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers))
    }

    @Test func icyTitleBecomesAShowValue() throws {
        let value = ICYAdapter().nowPlaying(for: .icyTitle("  Zur Person mit Maja Ellmenreich "), on: try station())
        #expect(value == NowPlaying(kind: .show, text: "Zur Person mit Maja Ellmenreich"))
    }

    @Test func ignoredTitleKeepsTheScreen() throws {
        let value = ICYAdapter().nowPlaying(for: .icyTitle("www.radioeins.de"), on: try station(ignoring: ["www.radioeins.de"]))
        #expect(value == nil)
    }

    @Test func dashIsNotSplitIntoATrack() throws {
        // ByteFM uses the dash in show names too, so the generic adapter keeps the line whole.
        let value = ICYAdapter().nowPlaying(for: .icyTitle("Electro Royale - Mit Martin Böttcher"), on: try station())
        #expect(value?.kind == .show)
        #expect(value?.artist == nil)
    }

    @Test func positionMeansNothingForALiveStream() throws {
        #expect(ICYAdapter().nowPlaying(for: .position(12), on: try station()) == nil)
    }

    @Test func websiteFromIcyURLHeader() throws {
        #expect(ICYAdapter.website(from: try response(["icy-url": "https://www.radioeins.de"]))?.absoluteString == "https://www.radioeins.de")
        #expect(ICYAdapter.website(from: try response(["Icy-Url": "www.byte.fm"]))?.absoluteString == "https://www.byte.fm")
        #expect(ICYAdapter.website(from: try response([:])) == nil)
        #expect(ICYAdapter.website(from: try response(["icy-url": "  "])) == nil)
        #expect(ICYAdapter.website(from: try response(["icy-url": "ftp://files.example"])) == nil)
    }

    @Test func stationWebsiteOverridesTheLookup() async throws {
        let override = try #require(URL(string: "https://override.example"))
        // With an override, the adapter does not touch the network.
        #expect(await ICYAdapter().website(for: try station(website: override)) == override)
    }

    @Test func liveStreamResolvesToItsOwnURL() async throws {
        let s = try station()
        let playable = try await ICYAdapter().resolve(s)
        #expect(playable.url == s.url)
        #expect(playable.mode == .live)
    }

    @Test func genericAdapterTakesAnyURL() throws {
        let url = try #require(URL(string: "https://unknown.example/live.mp3"))
        #expect(Adapters.adapter(for: url) is ICYAdapter)
    }

    @Test func lineJoinsArtistAndText() {
        #expect(NowPlaying(kind: .track, text: "Champagne", artist: "Remi Wolf").line == "Remi Wolf – Champagne")
        #expect(NowPlaying(kind: .show, text: "Zur Person").line == "Zur Person")
    }

    @Test func stationFileReadsWebsite() throws {
        let json = #"{"stations": [{"name": "A", "url": "https://a.example/s", "website": "https://a.example"}]}"#
        let stations = try StationFile.decode(Data(json.utf8))
        #expect(stations[0].website?.absoluteString == "https://a.example")
    }
}
