import Foundation
import Testing
@testable import Skala

/// The catalogue lookup: the match rule, the cascade and the answers of the
/// three catalogues, as they looked on 2026-12-20. The live test runs only
/// with SKALA_LIVE=1 in the environment.
struct RecordingTests {
    // MARK: Match

    @Test func theSameTrackMatchesDespiteSpellingAndVersionTags() {
        #expect(Match.artist("MEEK") == Match.artist("Meek"))
        #expect(Match.title("Can't look away") == Match.title("Can’t Look Away"))
        #expect(Match.title("Over You (Radio Edit)") == Match.title("Over You"))
        #expect(Match.title("Lisztomania - Remastered 2019") == Match.title("Lisztomania"))
        #expect(Match.title("Party [feat. X]") == Match.title("Party"))
        #expect(Match.title("Rock & Roll") == Match.title("Rock and Roll"))
        #expect(Match.artist("Troye Sivan & Charli xcx") == Match.artist("Troye Sivan"))
        #expect(Match.artist("Chet Faker feat. X") == Match.artist("Chet Faker"))
        #expect(Match.artist("The Cure") == Match.artist("Cure"))
        #expect(Match.artist("Beyoncé") == Match.artist("Beyonce"))
        #expect(Match.searchTitle("Over You (Radio Edit)") == "Over You")
    }

    @Test func anotherArtistOrTitleIsNoMatch() {
        let found = [
            Recording(artist: "Seafret Tribute Band", title: "Can't Look Away", catalogue: "t"),
            Recording(artist: "Seafret", title: "Can't Look Away (Acoustic Cover Medley)", catalogue: "t"),
            Recording(artist: "Seafret", title: "Atlantis", catalogue: "t"),
        ]
        #expect(Match.best(found, artist: "Seafret", title: "Can't look away")?.title == "Can't Look Away (Acoustic Cover Medley)")
        #expect(Match.best(Array(found.prefix(1) + found.suffix(1)), artist: "Seafret", title: "Can't look away") == nil)
    }

    @Test func aMatchWithCoverWinsOverOneWithout() {
        let cover = URL(string: "https://example.org/c.jpg")
        let found = [Recording(artist: "A", title: "T", catalogue: "t"), Recording(artist: "A", title: "T", artwork: cover, catalogue: "t")]
        #expect(Match.best(found, artist: "A", title: "T")?.artwork == cover)
    }

    // MARK: Cascade

    private struct FakeCatalogue: Catalogue {
        let name: String
        var found: [Recording] = []
        var fails = false
        let asked: Asked

        func search(artist: String, title: String) async throws -> [Recording] {
            await asked.add(name)
            if fails { throw AdapterError.http(name, 503) }
            return found
        }
    }

    private actor Asked {
        var names: [String] = []
        func add(_ name: String) { names.append(name) }
    }

    private let key = Key.recording(artist: "Seafret", title: "Can't look away")
    private func hit(_ catalogue: String) -> Recording {
        Recording(artist: "Seafret", title: "Can't Look Away", catalogue: catalogue)
    }

    @Test func theFirstCatalogueThatKnowsTheTrackWinsAndTheRestIsNotAsked() async throws {
        let asked = Asked()
        let provider = RecordingProvider(catalogues: [
            FakeCatalogue(name: "one", asked: asked),
            FakeCatalogue(name: "two", found: [hit("two")], asked: asked),
            FakeCatalogue(name: "three", found: [hit("three")], asked: asked),
        ])
        #expect(try await provider.fetch(key) == .recording(hit("two")))
        #expect(await asked.names == ["one", "two"])
    }

    @Test func aFailingCatalogueFallsBackToTheNext() async throws {
        let asked = Asked()
        let provider = RecordingProvider(catalogues: [
            FakeCatalogue(name: "one", fails: true, asked: asked),
            FakeCatalogue(name: "two", found: [hit("two")], asked: asked),
        ])
        #expect(try await provider.fetch(key) == .recording(hit("two")))
    }

    @Test func unknownEverywhereIsAFactButAFailureIsNot() async throws {
        let asked = Asked()
        let unknown = RecordingProvider(catalogues: [FakeCatalogue(name: "one", asked: asked), FakeCatalogue(name: "two", asked: asked)])
        #expect(try await unknown.fetch(key) == .recording(nil))
        let failed = RecordingProvider(catalogues: [FakeCatalogue(name: "one", fails: true, asked: asked), FakeCatalogue(name: "two", asked: asked)])
        await #expect(throws: AdapterError.http("one", 503)) { try await failed.fetch(key) }
    }

    @Test func onlyTracksWithArtistAndWithoutCoverAreLookedUp() {
        #expect(Key.recording(of: NowPlaying(kind: .track, text: "T", artist: "A")) == .recording(artist: "A", title: "T"))
        #expect(Key.recording(of: NowPlaying(kind: .track, text: "T", artist: "A", artwork: URL(string: "https://x.org/c.jpg"))) == nil)
        #expect(Key.recording(of: NowPlaying(kind: .track, text: "Serge Chaloff - Thanks For The Memory")) == nil)
        #expect(Key.recording(of: NowPlaying(kind: .headline, text: "Pflegegesetz", artist: "Anke Petermann")) == nil)
    }

    @Test func aTitleLineWithADashIsAGuessForTheCatalogues() {
        #expect(ICYAdapter.guess("Serge Chaloff - Thanks For The Memory") == NowPlaying.Guess(artist: "Serge Chaloff", title: "Thanks For The Memory"))
        #expect(ICYAdapter.guess("Electro Royale - Mit Martin Böttcher") == NowPlaying.Guess(artist: "Electro Royale", title: "Mit Martin Böttcher"))
        #expect(ICYAdapter.guess("Deutschlandfunk Nova mit Nik Potthoff") == nil)
        #expect(ICYAdapter.guess(" - Title") == nil)
        let station = Station(name: "ByteFM", url: URL(string: "https://streams.byte.fm/live/mp3-128/")!)
        let value = ICYAdapter().nowPlaying(for: .icyTitle("Serge Chaloff - Thanks For The Memory"), on: station)
        #expect(value?.kind == .show)
        #expect(Key.recording(of: value) == .recording(artist: "Serge Chaloff", title: "Thanks For The Memory"))
    }

    // MARK: Catalogue answers

    @Test func iTunesGivesALargeCoverAndALinkWithoutTrackingAndCompilationsLast() throws {
        let found = try ITunesCatalogue.parse(Data("""
            {"resultCount": 2, "results": [
              {"artistName": "Seafret", "trackName": "Can't Look Away", "collectionName": "Hits 2018",
               "collectionArtistName": "Various Artists", "releaseDate": "2018-03-01T12:00:00Z",
               "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/a/b/100x100bb.jpg",
               "trackViewUrl": "https://music.apple.com/de/album/x/1?i=2&uo=4"},
              {"artistName": "Seafret", "trackName": "Can't Look Away", "collectionName": "Most of Us Are Strangers",
               "releaseDate": "2018-04-06T12:00:00Z",
               "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/c/d/100x100bb.jpg",
               "trackViewUrl": "https://music.apple.com/de/album/y/3?i=4&uo=4"}]}
            """.utf8))
        #expect(found.map(\.album) == ["Most of Us Are Strangers", "Hits 2018"])
        #expect(found[0].artwork?.absoluteString == "https://is1-ssl.mzstatic.com/image/thumb/c/d/600x600bb.jpg")
        #expect(found[0].link?.absoluteString == "https://music.apple.com/de/album/y/3?i=4")
        #expect(found[0].year == 2018)
        #expect(found[0].catalogue == "iTunes")
    }

    @Test func deezerGivesItsLargeCoverAndReportsItsErrors() throws {
        let found = try DeezerCatalogue.parse(Data("""
            {"data": [{"title": "Lisztomania", "link": "https://www.deezer.com/track/1",
              "artist": {"name": "Phoenix"},
              "album": {"title": "Wolfgang Amadeus Phoenix", "cover_xl": "https://cdn-images.dzcdn.net/images/cover/x/1000x1000.jpg"}}]}
            """.utf8))
        #expect(found == [Recording(artist: "Phoenix", title: "Lisztomania", album: "Wolfgang Amadeus Phoenix",
                                    artwork: URL(string: "https://cdn-images.dzcdn.net/images/cover/x/1000x1000.jpg"),
                                    link: URL(string: "https://www.deezer.com/track/1"), catalogue: "Deezer")])
        #expect(throws: AdapterError.http("Deezer", 4)) {
            try DeezerCatalogue.parse(Data(#"{"error": {"type": "Exception", "message": "Quota limit exceeded", "code": 4}}"#.utf8))
        }
    }

    @Test func musicBrainzPrefersTheArtistsOwnReleaseForTheCover() throws {
        let found = try MusicBrainzCatalogue.parse(Data("""
            {"recordings": [{"id": "r1", "title": "back to friends", "first-release-date": "2024-12-04",
              "artist-credit": [{"name": "sombr", "joinphrase": ""}],
              "releases": [
                {"title": "Now That's What WE Call Music! 25", "status": "Official",
                 "release-group": {"id": "g1", "primary-type": "Album", "secondary-types": ["Compilation"]}},
                {"title": "back to friends", "status": "Official", "release-group": {"id": "g2", "primary-type": "Single"}}]}]}
            """.utf8))
        #expect(found.first?.album == "back to friends")
        #expect(found.first?.artwork?.absoluteString == "https://coverartarchive.org/release-group/g2/front-500")
        #expect(found.first?.link?.absoluteString == "https://musicbrainz.org/recording/r1")
        #expect(found.first?.year == 2024)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKALA_LIVE"] == "1"))
    func liveLookupOfRadioTracksThroughTheCascade() async throws {
        let provider = RecordingProvider()
        for (artist, title) in [("Seafret", "Can't look away"), ("Meek", "Terminally Verbal"), ("Chet Faker", "Over You (Radio Edit)")] {
            guard case .recording(let found) = try await provider.fetch(.recording(artist: artist, title: title)) else {
                Issue.record("no recording fact"); continue
            }
            #expect(found?.artwork != nil)
            print("live:", artist, "–", title, "→", found?.catalogue ?? "-", found?.album ?? "-", found?.year ?? 0, found?.artwork?.absoluteString ?? "-")
        }
        // ByteFM title lines (A6): a track is confirmed, a show name is not.
        for (line, known) in [("Serge Chaloff - Thanks For The Memory", true), ("Electro Royale - Mit Martin Böttcher", false)] {
            let key = try #require(Key.recording(of: NowPlaying(kind: .show, text: line, guess: ICYAdapter.guess(line))))
            guard case .recording(let found) = try await provider.fetch(key) else { Issue.record("no recording fact"); continue }
            #expect((found != nil) == known, "\(line)")
            print("live:", line, "→", found.map { "\($0.catalogue): \($0.album ?? "-")" } ?? "unknown, stays a show")
        }
    }
}
