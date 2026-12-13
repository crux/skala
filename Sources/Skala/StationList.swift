import Foundation
import Observation
import os

/// The station list from `~/.config/skala/stations.json`: stations and groups.
/// Reloads by itself when the file changes.
@Observable
final class StationList {
    /// The entries as the file has them, with their groups.
    private(set) var entries: [Entry] = []
    /// A message for the menu when the file cannot be read.
    private(set) var problem: String?
    /// Called after each successful load.
    @ObservationIgnored var onReload: (() -> Void)?

    /// All stations of the file, also those in static groups.
    var stations: [Station] { entries.flatMap(\.stations) }
    /// The sources of the dynamic groups.
    var sources: [Source] { entries.flatMap(\.sources) }

    let fileURL: URL
    @ObservationIgnored private var watcher: (any DispatchSourceFileSystemObject)?
    private let log = Logger(subsystem: Log.subsystem, category: "stations")

    static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".config/skala/stations.json")

    init(fileURL: URL = StationList.defaultURL) {
        self.fileURL = fileURL
    }

    func start() {
        seedIfMissing()
        load()
        watch()
    }

    func load() {
        do {
            entries = try StationFile.decode(Data(contentsOf: fileURL))
            problem = nil
            log.info("loaded \(self.stations.count) stations, \(self.sources.count) dynamic groups")
            onReload?()
        } catch {
            problem = "\(fileURL.lastPathComponent): \(Self.describe(error))"
            log.error("cannot load \(self.fileURL.path, privacy: .public): \(error)")
        }
    }

    /// Copies the bundled example on first launch.
    private func seedIfMissing() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: fileURL.path) else { return }
        guard let example = Bundle.main.url(forResource: "stations.example", withExtension: "json") else {
            log.error("no bundled stations.example.json")
            return
        }
        do {
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: example, to: fileURL)
            log.info("created \(self.fileURL.path, privacy: .public)")
        } catch {
            log.error("cannot create \(self.fileURL.path, privacy: .public): \(error)")
        }
    }

    /// Watches the file itself. Editors that save atomically replace the
    /// file; then the watch moves to the new file.
    private func watch() {
        watcher?.cancel()
        watcher = nil
        let fd = open(fileURL.path, O_EVTONLY)
        guard fd >= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated { self?.watch() }
            }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let events = self.watcher?.data else { return }
                self.load()
                if !events.isDisjoint(with: [.delete, .rename]) { self.watch() }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case DecodingError.dataCorrupted(let ctx): ctx.debugDescription
        case DecodingError.keyNotFound(let key, _): "missing \"\(key.stringValue)\""
        case DecodingError.typeMismatch(_, let ctx), DecodingError.valueNotFound(_, let ctx):
            "wrong value at \(ctx.codingPath.map(\.stringValue).joined(separator: "."))"
        case let error as CocoaError where error.code == .fileReadNoSuchFile: "file missing"
        default: error.localizedDescription
        }
    }
}
