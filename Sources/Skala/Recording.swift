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

/// Asks the catalogues in order and keeps the first match. When no catalogue
/// knows the track, that is the fact. When one failed, the provider fails, so
/// the queue tries again later instead of remembering a wrong "unknown".
nonisolated struct RecordingProvider: Provider {
    var catalogues: [any Catalogue] = Catalogues.all

    func provides(_ key: Key) -> Bool {
        if case .recording = key { true } else { false }
    }

    /// The catalogues pace themselves; the queue runs two lookups at a time.
    func host(for key: Key) -> String { "catalogues" }

    func fetch(_ key: Key) async throws -> Fact {
        guard case .recording(let artist, let title) = key else { throw AdapterError.nothingToPlay("catalogues") }
        var failure: (any Error)?
        for catalogue in catalogues {
            do {
                let found = try await catalogue.search(artist: artist, title: title)
                if let match = Match.best(found, artist: artist, title: title) { return .recording(match) }
            } catch {
                Logger(subsystem: Log.subsystem, category: "catalogue")
                    .info("\(catalogue.name, privacy: .public) failed for \(artist, privacy: .public) – \(title, privacy: .public): \(error.localizedDescription, privacy: .public)")
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
        return .recording(nil)
    }
}

/// The rule that decides whether a catalogue's recording is the radio's track.
/// The first credited artist must be the same, and the title without version
/// tags. Case, accents and punctuation do not count. A missing cover is better
/// than a wrong one, so there is no fuzzy match.
nonisolated enum Match {
    static func best(_ found: [Recording], artist: String, title: String) -> Recording? {
        let wantedArtist = Self.artist(artist), wantedTitle = Self.title(title)
        guard !wantedArtist.isEmpty, !wantedTitle.isEmpty else { return nil }
        let matches = found.filter { Self.artist($0.artist) == wantedArtist && Self.title($0.title) == wantedTitle }
        return matches.first { $0.artwork != nil } ?? matches.first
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
