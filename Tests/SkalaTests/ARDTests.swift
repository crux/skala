import Foundation
import Testing
@testable import Skala

/// The ARD provider on JSON shaped like programm-api.ard.de (seen 2026-12-20).
/// The live test runs only with SKALA_LIVE=1 in the environment.
struct ARDTests {
    private func entry(_ json: String) throws -> ARDProvider.Entry {
        try JSONDecoder().decode(ARDProvider.Entry.self, from: Data(json.utf8))
    }

    @Test func knownStationsHaveTheirIds() throws {
        func urn(_ s: String) throws -> String? { ARDProvider.urn(for: try #require(URL(string: s))) }
        #expect(try urn("https://dispatcher.rndfnk.com/rbb/radioeins/live/mp3/128/stream.mp3")?.hasSuffix("b10db8e5de2aab87") == true)
        #expect(try urn("https://dispatcher.rndfnk.com/rbb/inforadio/live/mp3/128/stream.mp3")?.hasSuffix("cb6df5483c778969") == true)
        #expect(try urn("https://st01.sslstream.dlf.de/dlf/01/high/aac/stream.aac")?.hasSuffix("0eb08467930ac916") == true)
        #expect(try urn("https://st03.sslstream.dlf.de/dlf/03/high/aac/stream.aac")?.hasSuffix("852d5b4d3a03126f") == true)
        #expect(try urn("https://streams.byte.fm/live/mp3-128/") == nil)
        #expect(ARDProvider().provides(.nowPlaying(try #require(URL(string: "https://streams.byte.fm/live/mp3-128/")))) == false)
    }

    @Test func musicIsATrackWithCoverUntilItsEndPlusTenSeconds() throws {
        let e = try entry("""
            {"title": "Frei-Talk", "subTitle": "Mit Sophia Wetzke",
             "clip": {"type": "music", "artist": "Chet Faker", "title": "Over You (Radio Edit)",
                      "start": "2026-12-20T11:05:23+0100", "end": "2026-12-20T11:08:53+0100",
                      "image": {"url": "https://programm-api.ard.de/radioimages/cover/H/x_1_1.png?w={width}"}}}
            """)
        let end = try #require(ARDProvider.date("2026-12-20T11:08:53+0100"))
        let value = ARDProvider.value(of: e, now: end.addingTimeInterval(-120))
        #expect(value.kind == .track)
        #expect(value.line == "Chet Faker – Over You (Radio Edit)")
        #expect(value.artwork?.absoluteString == "https://programm-api.ard.de/radioimages/cover/H/x_1_1.png?w=600")
        let during = end.addingTimeInterval(-120)
        #expect(ARDProvider.validity(of: e.clip, now: during) == end.addingTimeInterval(10))
        // After the end, while ARD has not published the next track yet: soon at
        // first, then calmly (seen with DLF Nova, a host talking between songs).
        #expect(ARDProvider.validity(of: e.clip, now: end.addingTimeInterval(30)) == end.addingTimeInterval(45))
        #expect(ARDProvider.validity(of: e.clip, now: end.addingTimeInterval(120)) == end.addingTimeInterval(150))
    }

    @Test func aSongThatEndedAMinuteAgoGivesWayToTheShow() throws {
        let e = try entry("""
            {"title": "Deutschlandfunk Nova", "subTitle": "mit Nik Potthoff",
             "clip": {"type": "music", "artist": "Seafret", "title": "Can't look away",
                      "start": "2026-12-20T11:34:00+0100", "end": "2026-12-20T11:37:28+0100"}}
            """)
        let end = try #require(ARDProvider.date("2026-12-20T11:37:28+0100"))
        #expect(ARDProvider.value(of: e, now: end.addingTimeInterval(45)).kind == .track)
        #expect(ARDProvider.value(of: e, now: end.addingTimeInterval(75)) == NowPlaying(kind: .show, text: "Deutschlandfunk Nova · mit Nik Potthoff"))
    }

    @Test func spokenClipsAreHeadlinesAndShortClipsShowTheShow() throws {
        let audio = try entry("""
            {"title": "Informationen am Mittag", "clip": {"type": "audio", "artist": "Anke Petermann",
             "title": "Pflegeneuordnungsgesetz", "start": "2026-12-20T12:10:00+0100", "end": "2026-12-20T12:15:00+0100"}}
            """)
        #expect(ARDProvider.value(of: audio, now: .distantPast) == NowPlaying(kind: .headline, text: "Pflegeneuordnungsgesetz",
                                                           artist: "Anke Petermann", start: ARDProvider.date("2026-12-20T12:10:00+0100")))
        let weather = try entry("""
            {"title": "Frei-Talk", "subTitle": "Mit Sophia Wetzke", "clip": {"type": "weather", "title": "Wetter"}}
            """)
        #expect(ARDProvider.value(of: weather, now: .distantPast) == NowPlaying(kind: .show, text: "Frei-Talk · Mit Sophia Wetzke"))
        let now = Date()
        #expect(ARDProvider.validity(of: weather.clip, now: now) == now.addingTimeInterval(30))
    }

    @Test func recentTracksAreTheMusicThatStartedNewestFirst() throws {
        let channel = try JSONDecoder().decode(ARDProvider.Channel.self, from: Data("""
            {"events": [{"clips": [
              {"type": "music", "artist": "A", "title": "One", "start": "2026-12-20T11:00:00+0100"},
              {"type": "traffic", "title": "Verkehr", "start": "2026-12-20T11:04:00+0100"},
              {"type": "music", "artist": "B", "title": "Two", "start": "2026-12-20T11:05:00+0100"},
              {"type": "music", "artist": "C", "title": "Later", "start": "2026-12-20T11:30:00+0100"}
            ]}]}
            """.utf8))
        let now = try #require(ARDProvider.date("2026-12-20T11:10:00+0100"))
        #expect(ARDProvider.tracks(in: channel, now: now).map(\.line) == ["B – Two", "A – One"])
    }

    @Test func placeholdersAndSharedStationPicturesAreNoCovers() throws {
        #expect(ARDProvider.cover("https://programm-api.ard.de/radioimages/cover/B/BdKyQwiNd3ppyrutjWHN_w_1_1.png?w={width}") == nil)
        #expect(ARDProvider.cover("https://programm-api.ard.de/radioimages/cover/J/J27aFLxSrrrxZXUsJviH5Q_1_1.png?w={width}") == nil)
        let station = "https://programm-api.ard.de/radioimages/cover/S/station_1_1.png?w={width}"
        let own = "https://programm-api.ard.de/radioimages/cover/O/own_1_1.png?w={width}"
        let channel = try JSONDecoder().decode(ARDProvider.Channel.self, from: Data("""
            {"events": [{"clips": [
              {"type": "news", "title": "Nachrichten", "start": "2026-12-20T11:00:00+0100", "image": {"url": "\(station)"}},
              {"type": "music", "artist": "A", "title": "One", "start": "2026-12-20T11:02:00+0100", "image": {"url": "\(station)"}},
              {"type": "music", "artist": "B", "title": "Two", "start": "2026-12-20T11:05:00+0100", "image": {"url": "\(station)"}},
              {"type": "music", "artist": "C", "title": "Three", "start": "2026-12-20T11:08:00+0100", "image": {"url": "\(own)"}}
            ]}]}
            """.utf8))
        let now = try #require(ARDProvider.date("2026-12-20T11:10:00+0100"))
        #expect(ARDProvider.tracks(in: channel, now: now).map(\.artwork) == [ARDProvider.cover(own), nil, nil])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKALA_LIVE"] == "1"))
    func liveNowAndRecentForRadioeins() async throws {
        let stream = try #require(URL(string: "https://dispatcher.rndfnk.com/rbb/radioeins/live/mp3/128/stream.mp3"))
        guard case .nowPlaying(let value, let until) = try await ARDProvider().fetch(.nowPlaying(stream)) else {
            Issue.record("no now-playing fact"); return
        }
        #expect(until > Date())
        guard case .tracks(let tracks) = try await ARDProvider().fetch(.recentTracks(stream)) else {
            Issue.record("no tracks"); return
        }
        print("live: now", value.kind, value.line, "until", until, "| recent:", tracks.prefix(3).map(\.line))
    }
}
