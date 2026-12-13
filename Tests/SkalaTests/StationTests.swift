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
        let stations = try StationFile.decode(Data(json.utf8)).flatMap(\.stations)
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

    @Test func exampleFileIsValid() throws {
        let root = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let stations = try StationFile.decode(Data(contentsOf: root.appending(path: "stations.example.json"))).flatMap(\.stations)
        #expect(!stations.isEmpty)
    }
}
