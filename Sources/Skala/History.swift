import Foundation
import Observation
import os

/// One item that played on one channel: a track, a show or a headline.
nonisolated struct Heard: Equatable, Identifiable, Sendable {
    let id: UUID
    let station: String
    let stream: URL
    /// As the source gave it. A catalogue can confirm a guess later (A6), so
    /// the displays show it through InfoStore.confirmed.
    let value: NowPlaying
    let start: Date
    /// Nil while it plays.
    var end: Date?
    /// For an on-demand item: its page and the position where the item started.
    var page: URL? = nil
    var position: TimeInterval? = nil
    /// True once the logbook has the item.
    var written = false
}

/// What played while skala played, across all channels and stations. It is
/// personal data, not a cache: the facts of the InfoStore describe the world,
/// the history describes Dirk's listening (L2). In memory it feeds the heard
/// list of a station without a track list of its own, such as ByteFM. On disk
/// the logbook keeps every item for good.
@Observable final class History {
    /// Oldest first.
    private(set) var entries: [Heard] = []
    @ObservationIgnored private let player: Player?
    @ObservationIgnored private let info: InfoStore?
    @ObservationIgnored private let logbook: Logbook?
    @ObservationIgnored private let now: () -> Date
    /// The most entries in memory, across all stations.
    static let limit = 500
    /// Shorter items do not go to the logbook: slogans, jingles, a quick zap.
    static let minimumLength: TimeInterval = 30
    /// The same item again within this time continues it, for example after a pause.
    static let resumeWithin: TimeInterval = 600

    init(player: Player?, info: InfoStore? = nil, logbook: Logbook? = nil, now: @escaping () -> Date = Date.init) {
        self.player = player
        self.info = info
        self.logbook = logbook
        self.now = now
        track()
    }

    /// What played on a station, newest first.
    func heard(on stream: URL, limit: Int = 50) -> [Heard] {
        Array(entries.filter { $0.stream == stream }.suffix(limit).reversed())
    }

    /// Follows what the sources say, while something plays.
    private func track() {
        guard let player else { return }
        let (station, value, playing, page) = withObservationTracking {
            (player.station, player.sourceValue, player.isActive, player.page)
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
        // Read without tracking: the position moves every second.
        let position = player.isOnDemand ? player.position : nil
        record(station: station, value: value, playing: playing, page: page, position: position)
    }

    /// Opens an entry for a new value on the playing channel. The entry before
    /// it is then complete and goes to the logbook. The same value again
    /// changes nothing; after a short pause it goes on.
    func record(station: Station?, value: NowPlaying?, playing: Bool, page: URL? = nil, position: TimeInterval? = nil) {
        guard playing, let station, let value, !value.text.isEmpty else { return close() }
        if let last = entries.indices.last, entries[last].stream == station.url, entries[last].value.line == value.line {
            if let end = entries[last].end, now().timeIntervalSince(end) > Self.resumeWithin {
                // Too long ago: a new entry below.
            } else {
                entries[last].end = nil
                return
            }
        }
        close()
        if let last = entries.indices.last { write(last) }
        entries.append(Heard(id: UUID(), station: station.name, stream: station.url, value: value, start: now(),
                             page: page, position: position))
        Logger(subsystem: Log.subsystem, category: "history").debug("heard \(value.line, privacy: .public) on \(station.name, privacy: .public)")
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// At quit: the last item ends and goes to the logbook.
    func flush() {
        close()
        if let last = entries.indices.last { write(last) }
    }

    private func close() {
        guard let last = entries.indices.last, entries[last].end == nil else { return }
        entries[last].end = now()
    }

    private func write(_ index: Int) {
        let entry = entries[index]
        guard !entry.written, let logbook, let end = entry.end, end.timeIntervalSince(entry.start) >= Self.minimumLength else { return }
        entries[index].written = true
        logbook.append(Logbook.Line(entry, confirmed: info?.confirmed(entry.value), recording: info?.recording(of: entry.value)))
    }
}

/// The history on disk: one JSON line per item, in a file per month, in
/// ~/.config/skala/history (L2). Lines are only ever appended. A like will be
/// one more line in the same file that names its item (L3).
nonisolated struct Logbook: Sendable {
    static let defaultDirectory = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/skala/history")

    let directory: URL

    /// One item as it is written. Missing values are left out of the line.
    struct Line: Codable, Equatable, Sendable {
        var type = "heard"
        var id: UUID
        var start: Date
        var end: Date
        var channel: String
        var url: URL
        var kind: String
        var artist: String?
        var title: String
        var album: String?
        var year: Int?
        var cover: URL?
        var link: URL?
        /// The catalogue that confirmed the track, for example "iTunes".
        var catalogue: String?
        /// For a near match: its score, and the title the catalogue knows.
        var match: Double?
        var catalogueTitle: String?
        /// The line as the source sent it, when a catalogue confirmed another reading.
        var source: String?
        /// An on-demand item: its page and where in it the item started, for replay.
        var page: URL?
        var position: Double?
    }

    /// The file of the month in which an item started: 2026-12.jsonl.
    func file(for date: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return directory.appending(path: "\(formatter.string(from: date)).jsonl")
    }

    func append(_ line: Line) {
        write(line, month: line.start)
    }

    /// Appends one line of any kind, for example a like, to the file of a month.
    func write<Value: Encodable>(_ value: Value, month: Date) {
        let file = file(for: month)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: file.path) {
                FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: try Self.encoder.encode(value) + Data("\n".utf8))
        } catch {
            Logger(subsystem: Log.subsystem, category: "history").error("cannot write the history: \(error, privacy: .public)")
        }
    }

    /// The heard items of one month, for the tests and for a later view.
    func lines(of month: Date) -> [Line] {
        guard let text = try? String(contentsOf: file(for: month), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { decode(Data($0.utf8), as: Line.self, type: "heard") }
    }

    /// The lines of the given types from every month, oldest month first. A
    /// byte search skips the other lines without parsing them, so a history of
    /// years reads fast; the decoder checks the type again.
    func lines(ofTypes types: [String]) -> [Data] {
        let marks = types.map { Data("\"type\":\"\($0)\"".utf8) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".jsonl") }.sorted().flatMap { name -> [Data] in
            guard let data = try? Data(contentsOf: directory.appending(path: name)) else { return [] }
            return data.split(separator: UInt8(ascii: "\n")).filter { line in
                marks.contains { line.range(of: $0) != nil }
            }
        }
    }

    /// A line of the given type, or nil.
    func decode<Value: Decodable>(_ data: Data, as kind: Value.Type, type: String) -> Value? {
        guard (try? Self.decoder.decode(Typed.self, from: data))?.type == type else { return nil }
        return try? Self.decoder.decode(kind, from: data)
    }

    /// Only the type of a line: "heard", "like" or "unlike".
    private struct Typed: Decodable { let type: String }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

nonisolated extension Logbook.Line {
    /// The line for an item, as a catalogue confirmed it.
    init(_ entry: Heard, confirmed: NowPlaying?, recording: Recording?) {
        let shown = confirmed ?? entry.value
        self.init(
            id: entry.id, start: entry.start, end: entry.end ?? entry.start,
            channel: entry.station, url: entry.stream, kind: shown.kind.rawValue,
            artist: shown.artist, title: shown.text,
            album: recording?.album, year: recording?.year,
            cover: shown.artwork ?? recording?.artwork,
            link: entry.value.link ?? recording?.link,
            catalogue: recording?.catalogue,
            match: recording?.score,
            catalogueTitle: recording.flatMap { $0.isExact ? nil : $0.title },
            source: shown.line == entry.value.line ? nil : entry.value.line,
            page: entry.page, position: entry.position)
    }
}
