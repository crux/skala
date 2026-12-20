import Foundation

/// What plays on the ARD stations, from ARD's own programme service, the one
/// the ARD Sounds web player uses (design note, "Augmentation"; research of
/// 2026-12-11). It is internal and not documented, and it needs no key.
///
///     now:     https://programm-api.ard.de/radio/api/now?ids=<urn>
///     history: https://programm-api.ard.de/radio/api/channel/<urn>?pastHours=1
///
/// The clip type answers the title types of D1: music is a track; audio and
/// news are headlines; anything else (live, weather, traffic) shows the show,
/// so a short clip does not push the programme off the screen.
nonisolated struct ARDProvider: Provider {
    static let apiHost = "programm-api.ard.de"

    /// The ARD Sounds livestream id of each known station, by a part of its stream URL.
    static let stations: [(path: String, urn: String)] = [
        ("/rbb/radioeins/", "urn:ard:permanent-livestream:b10db8e5de2aab87"),
        ("/rbb/inforadio/", "urn:ard:permanent-livestream:cb6df5483c778969"),
        ("/dlf/01/", "urn:ard:permanent-livestream:0eb08467930ac916"),
        ("/dlf/03/", "urn:ard:permanent-livestream:852d5b4d3a03126f"),
    ]

    static func urn(for stream: URL) -> String? {
        guard let host = stream.host()?.lowercased(),
              host.hasSuffix("rndfnk.com") || host.hasSuffix("sslstream.dlf.de") else { return nil }
        let path = stream.path()
        return stations.first { path.contains($0.path) }?.urn
    }

    func provides(_ key: Key) -> Bool {
        switch key {
        case .nowPlaying(let stream), .recentTracks(let stream): Self.urn(for: stream) != nil
        default: false
        }
    }

    func host(for key: Key) -> String { Self.apiHost }

    func fetch(_ key: Key) async throws -> Fact {
        switch key {
        case .nowPlaying(let stream):
            guard let urn = Self.urn(for: stream),
                  let url = URL(string: "https://\(Self.apiHost)/radio/api/now?ids=\(urn)") else { break }
            let entries = try JSONDecoder().decode([Entry].self, from: try await Self.get(url))
            guard let entry = entries.first else { throw AdapterError.nothingToPlay("ARD") }
            let now = Date()
            return .nowPlaying(Self.value(of: entry, now: now), until: Self.validity(of: entry.clip, now: now))
        case .recentTracks(let stream):
            guard let urn = Self.urn(for: stream),
                  let url = URL(string: "https://\(Self.apiHost)/radio/api/channel/\(urn)?pastHours=1") else { break }
            let channel = try JSONDecoder().decode(Channel.self, from: try await Self.get(url))
            return .tracks(Self.tracks(in: channel, now: Date()))
        default:
            break
        }
        throw AdapterError.nothingToPlay("ARD")
    }

    // MARK: Mapping, without network

    /// The display value of a programme entry (D1). A song that ended more
    /// than a minute ago no longer plays, though ARD still reports it while the
    /// host talks: then the show is on screen (A5).
    static func value(of entry: Entry, now: Date) -> NowPlaying {
        let show = [entry.title, entry.subTitle].compactMap { $0?.trimmed.nilIfEmpty }.joined(separator: " · ")
        guard let clip = entry.clip, let title = clip.title?.trimmed.nilIfEmpty else {
            return NowPlaying(kind: .show, text: show)
        }
        switch clip.type {
        case "music":
            if let end = date(clip.end), now.timeIntervalSince(end) > 60, !show.isEmpty {
                return NowPlaying(kind: .show, text: show)
            }
            return NowPlaying(kind: .track, text: title, artist: clip.artist?.trimmed.nilIfEmpty,
                              artwork: cover(clip.image?.url), start: date(clip.start))
        case "audio", "news":
            return NowPlaying(kind: .headline, text: title, artist: clip.artist?.trimmed.nilIfEmpty, start: date(clip.start))
        default:
            return NowPlaying(kind: .show, text: show.isEmpty ? title : show)
        }
    }

    /// Until when the value holds. A track ends when its clip ends; ARD
    /// publishes the next one 6 to 14 seconds later, so the store asks again at
    /// the end plus 10 seconds. If ARD still reports a finished track (a host
    /// talks between songs), it asks after 15 seconds during the first minute,
    /// then calmly every 30. Other clips carry a made-up end, so 30 seconds.
    static func validity(of clip: Clip?, now: Date) -> Date {
        guard let clip, clip.type == "music", let end = date(clip.end) else { return now.addingTimeInterval(30) }
        let due = end.addingTimeInterval(10)
        if due > now { return min(due, now.addingTimeInterval(600)) }
        return now.addingTimeInterval(now.timeIntervalSince(end) < 60 ? 15 : 30)
    }

    /// The music of the last hour that has started, newest first.
    static func tracks(in channel: Channel, now: Date) -> [NowPlaying] {
        let clips = channel.events.flatMap(\.clips)
        // A picture that several items share is the station's, not a cover.
        let uses = Dictionary(grouping: clips.compactMap { $0.image?.url }, by: { $0 }).mapValues(\.count)
        return clips
            .filter { $0.type == "music" }
            .compactMap { clip -> NowPlaying? in
                guard let title = clip.title?.trimmed.nilIfEmpty, let start = date(clip.start), start <= now else { return nil }
                let image = clip.image?.url.flatMap { uses[$0, default: 0] > 2 ? nil : $0 }
                return NowPlaying(kind: .track, text: title, artist: clip.artist?.trimmed.nilIfEmpty,
                                  artwork: cover(image), start: start)
            }
            .sorted { ($0.start ?? .distantPast) > ($1.start ?? .distantPast) }
    }

    /// Pictures that ARD gives a track without a cover of its own: a green
    /// placeholder for DLF Nova, a station picture for Deutschlandfunk (seen
    /// 2026-12-20). Skala shows no cover rather than these.
    static let placeholders = ["BdKyQwiNd3ppyrutjWHN_w", "J27aFLxSrrrxZXUsJviH5Q"]

    /// ARD gives image URLs with a width placeholder: "…png?w={width}".
    static func cover(_ template: String?) -> URL? {
        guard let template, !placeholders.contains(where: template.contains) else { return nil }
        return URL(string: template.replacingOccurrences(of: "{width}", with: "600"))
    }

    /// ARD dates look like "2026-12-20T11:08:53+0100".
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return formatter.date(from: text)
    }

    private static func get(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15))
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw AdapterError.http("ARD", http.statusCode)
        }
        return data
    }

    // MARK: Service data, only the fields skala uses

    struct Entry: Decodable {
        let title: String?
        let subTitle: String?
        let clip: Clip?
    }

    struct Clip: Decodable {
        let type: String?
        let artist: String?
        let title: String?
        let start: String?
        let end: String?
        let image: Image?

        struct Image: Decodable { let url: String? }
    }

    struct Channel: Decodable {
        let events: [Event]
        struct Event: Decodable { let clips: [Clip] }
    }
}

nonisolated private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
