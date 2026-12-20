import Foundation
import os

// Covers for tracks whose source has none of its own (design note,
// "Augmentation"). A display that shows such a track posts the need
// Key.recording(artist:title:). The RecordingProvider asks the music
// catalogues in their order and keeps the first match. Skala depends only on
// the Catalogue interface; which catalogues there are, and in which order,
// is one list (Catalogues.all).

/// A recording as a music catalogue knows it.
nonisolated struct Recording: Codable, Equatable, Sendable {
    var artist: String
    var title: String
    var album: String? = nil
    var year: Int? = nil
    var artwork: URL? = nil
    /// The recording's page in the catalogue, for "Open in …" later.
    var link: URL? = nil
    /// The catalogue that found it, for example "iTunes".
    var catalogue: String
    /// How close it is to what the station sent, from 0 to 1 (Match.score).
    /// Nil: an exact match, also for entries cached before scores existed.
    var score: Double? = nil

    var match: Double { score ?? 1 }
    var isExact: Bool { match >= 1 }
}

/// A music catalogue that finds recordings by artist and title. It gives its
/// candidates; the Match rule decides, the same for every catalogue.
nonisolated protocol Catalogue: Sendable {
    var name: String { get }
    func search(artist: String, title: String) async throws -> [Recording]
}

/// The catalogues in the order in which Skala asks them. The first is the
/// best fit; the others are fallbacks when it does not know a track or fails.
nonisolated enum Catalogues {
    static let all: [any Catalogue] = [ITunesCatalogue(), DeezerCatalogue(), MusicBrainzCatalogue()]

    /// An honest client name with a contact, as MusicBrainz asks for.
    static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return "skala/\(version) ( https://github.com/crux/skala )"
    }()

    static func get(_ url: URL, from source: String) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw AdapterError.http(source, http.statusCode)
        }
        return data
    }
}

/// Preferences without a menu item, for `defaults write com.crux.skala <key> …`.
nonisolated enum Preferences {
    /// False: skala asks no music catalogue (cover-free mode). The catalogues
    /// then learn nothing about what plays; tracks without a cover of their
    /// own keep none, and a title line such as ByteFM's stays as sent.
    static var lookUpCovers: Bool {
        UserDefaults.standard.object(forKey: "lookUpCovers") as? Bool ?? true
    }

    /// How close a catalogue's recording must be to count, from 0.5 to 1
    /// (Match.score). 1 accepts only exact matches. Skala keeps the best
    /// candidate with its score, so a change counts at once, without a new lookup.
    static var matchThreshold: Double {
        let value = UserDefaults.standard.object(forKey: "matchThreshold") as? Double ?? Match.defaultThreshold
        return min(max(value, Match.floor), 1)
    }
}

/// Asks the catalogues in order and stops at the first candidate that reaches
/// the threshold. Otherwise it keeps the best candidate of all, with its score:
/// it counts when the threshold goes down later. When a catalogue was busy or
/// failed and none reached the threshold, the fact holds for a day only, so
/// skala asks again tomorrow without retrying now.
nonisolated struct RecordingProvider: Provider {
    var catalogues: [any Catalogue] = Catalogues.all
    /// Cover-free mode: with lookups off, no artist or title leaves the machine.
    var enabled: @Sendable () -> Bool = { Preferences.lookUpCovers }
    var threshold: @Sendable () -> Double = { Preferences.matchThreshold }
    static let retryAfterFailure: TimeInterval = 24 * 3600

    func provides(_ key: Key) -> Bool {
        guard enabled(), case .recording = key else { return false }
        return true
    }

    /// The catalogues pace themselves; the queue runs two lookups at a time.
    func host(for key: Key) -> String { "catalogues" }

    func fetch(_ key: Key) async throws -> Fact {
        guard case .recording(let artist, let title) = key else { throw AdapterError.nothingToPlay("catalogues") }
        let threshold = threshold()
        var best: Recording?
        var failed = false
        for catalogue in catalogues {
            do {
                let found = try await catalogue.search(artist: artist, title: title)
                guard let candidate = Match.best(found, artist: artist, title: title) else { continue }
                if candidate.match >= threshold { return .recording(candidate, until: nil) }
                if candidate.match > best?.match ?? 0 { best = candidate }
            } catch {
                Logger(subsystem: Log.subsystem, category: "catalogue")
                    .info("\(catalogue.name, privacy: .public) failed for \(artist, privacy: .public) – \(title, privacy: .public): \(error.localizedDescription, privacy: .public)")
                failed = true
            }
        }
        return .recording(best, until: failed ? Date().addingTimeInterval(Self.retryAfterFailure) : nil)
    }
}

/// How close a catalogue's recording is to the radio's track, as a number.
/// Both sides are normalised first: the first credited artist, the title
/// without version tags, no case, accents or punctuation. Then the score is
/// 1 minus the share of letters that differ (edit distance, where two swapped
/// neighbours count as one change), for the artist and for the title; the
/// lower of the two counts. Different numbers make it
/// 0, so "Part 1" never matches "Part 2". 1 is an exact match.
nonisolated enum Match {
    /// A missing "of" in a title of 30 letters gives about 0.9, "Chico Buraque"
    /// for "Chico Buarque" 0.92; "Intro" and "Outro" give 0.6. Dirk lowered it
    /// from 0.85 after real use. A missing cover is better than a wrong one.
    static let defaultThreshold = 0.81
    /// Below this a candidate is not kept at all.
    static let floor = 0.5

    /// The closest candidate with its score, nil when none reaches the floor.
    /// At the same score the one with a cover wins.
    static func best(_ found: [Recording], artist: String, title: String) -> Recording? {
        let wantedArtist = Self.artist(artist), wantedTitle = Self.title(title)
        guard !wantedArtist.isEmpty, !wantedTitle.isEmpty else { return nil }
        let scored = found.map { candidate -> Recording in
            var scored = candidate
            let value = min(similarity(Self.artist(candidate.artist), wantedArtist), similarity(Self.title(candidate.title), wantedTitle))
            scored.score = value >= 1 ? nil : value
            return scored
        }
        let kept = scored.filter { $0.match >= floor }
        guard let top = kept.map(\.match).max() else { return nil }
        let closest = kept.filter { $0.match == top }
        return closest.first { $0.artwork != nil } ?? closest.first
    }

    /// The score of two normalised texts: 1 minus the edit distance per letter
    /// of the longer one. Texts with different numbers score 0.
    static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        func numbers(_ text: String) -> [Substring] { text.split { !$0.isNumber } }
        guard numbers(a) == numbers(b) else { return 0 }
        let x = Array(a), y = Array(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return max(0, 1 - Double(distance(x, y)) / Double(max(x.count, y.count)))
    }

    /// Changes from one text to the other: a letter added, left out or
    /// replaced, or two neighbours swapped (optimal string alignment).
    static func distance(_ x: [Character], _ y: [Character]) -> Int {
        guard !x.isEmpty else { return y.count }
        guard !y.isEmpty else { return x.count }
        var d = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[x.count][y.count]
    }

    /// The first credited artist: "Troye Sivan & X" → "troye sivan", "The Cure" → "cure".
    static func artist(_ text: String) -> String {
        var folded = fold(text)
        for separator in [" feat. ", " feat ", " ft. ", " ft ", " featuring ", " & ", " and ", " x ", " with ", " vs. ", " vs ", ", ", " + ", " / "] {
            if let range = folded.range(of: separator) { folded = String(folded[..<range.lowerBound]) }
        }
        var cleaned = clean(folded)
        if cleaned.hasPrefix("the ") { cleaned.removeFirst(4) }
        return cleaned
    }

    /// The title without version tags: "Over You (Radio Edit)" → "over you".
    static func title(_ text: String) -> String {
        clean(fold(searchTitle(text)).replacingOccurrences(of: "&", with: " and "))
    }

    /// The title for a search: without "(…)", "[…]", "- Radio Edit" and "feat. …".
    static func searchTitle(_ text: String) -> String {
        var title = text.replacing(/\s*[\(\[][^\)\]]*[\)\]]/, with: "")
        if let range = title.range(of: " - ") { title = String(title[..<range.lowerBound]) }
        title = title.replacing(/(?i)\s+(feat\.?|ft\.?|featuring)\s.*$/, with: "")
        return title.trimmingCharacters(in: .whitespaces)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Letters and digits only: apostrophes go, other marks separate words.
    private static func clean(_ text: String) -> String {
        let apostrophes: Set<Character> = ["'", "’", "‘", "`", "´"]
        let words = String(text.compactMap { character -> Character? in
            if apostrophes.contains(character) { return nil }
            return character.isLetter || character.isNumber ? character : " "
        })
        return words.split(separator: " ").joined(separator: " ")
    }
}

/// Keeps the requests to one catalogue apart, within its published limit.
actor Pace {
    private let interval: Duration
    private var next = ContinuousClock.now

    init(seconds: Double) {
        interval = .seconds(seconds)
    }

    func turn() async {
        let now = ContinuousClock.now
        let at = max(now, next)
        next = at + interval
        if at > now { try? await Task.sleep(until: at, clock: .continuous) }
    }
}
