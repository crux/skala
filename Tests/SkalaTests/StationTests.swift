import Foundation
import Testing
@testable import Skala

struct StationTests {
    @Test func decodesWithAndWithoutIgnoreTitles() throws {
        let json = """
            {"stations": [
              {"name": "A", "url": "https://a.example/stream"},
              {"name": "B", "url": "https://b.example/stream", "ignoreTitles": ["Slogan"]}
            ]}
            """
        let stations = try StationFile.decode(Data(json.utf8))
        #expect(stations.map(\.name) == ["A", "B"])
        #expect(stations[0].ignoreTitles.isEmpty)
        #expect(stations[1].ignoreTitles == ["Slogan"])
    }

    @Test func rejectsStationWithoutURL() {
        #expect(throws: DecodingError.self) {
            try StationFile.decode(Data(#"{"stations": [{"name": "A"}]}"#.utf8))
        }
    }

    @Test func displayTitleSkipsIgnoredAndEmptyTitles() throws {
        let station = Station(
            name: "R", url: try #require(URL(string: "https://r.example")),
            ignoreTitles: ["radioeins vom rbb"])
        #expect(station.displayTitle("  Show mit Ray  ") == "Show mit Ray")
        #expect(station.displayTitle("Radioeins vom RBB") == nil)
        #expect(station.displayTitle("   ") == nil)
    }

    @Test func neighborWrapsAtBothEnds() throws {
        let stations = try ["a", "b", "c"].map {
            Station(name: $0, url: try #require(URL(string: "https://\($0).example")))
        }
        #expect(stations.neighbor(of: stations[2], offset: 1)?.name == "a")
        #expect(stations.neighbor(of: stations[0], offset: -1)?.name == "c")
        #expect(stations.neighbor(of: nil, offset: 1)?.name == "a")
        #expect([Station]().neighbor(of: nil, offset: 1) == nil)
    }

    @Test func exampleFileIsValid() throws {
        let root = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let stations = try StationFile.decode(Data(contentsOf: root.appending(path: "stations.example.json")))
        #expect(!stations.isEmpty)
    }
}
