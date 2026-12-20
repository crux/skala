import Foundation
import Testing
@testable import Skala

/// Holds fetches back until the test opens it.
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// Records the keys in the order the provider starts them.
private actor FetchLog {
    private(set) var keys: [Key] = []
    func add(_ key: Key) { keys.append(key) }
}

private struct FakeProvider: Provider {
    let gate: Gate
    let log: FetchLog
    var fails = false

    func provides(_ key: Key) -> Bool { true }

    func fetch(_ key: Key) async throws -> Fact {
        await log.add(key)
        await gate.wait()
        if fails { throw AdapterError.http("fake", 500) }
        switch key {
        case .image: return .image(Data([1, 2, 3]))
        case .website: return .website(URL(string: "https://example.org"))
        case .channels: return .channels([])
        case .nowPlaying: return .nowPlaying(NowPlaying(kind: .track, text: "T"), until: Date().addingTimeInterval(1.2))
        case .recentTracks: return .tracks([])
        case .recording(let artist, let title): return .recording(Recording(artist: artist, title: title, catalogue: "fake"), until: nil)
        }
    }
}

@MainActor
struct AugmentationTests {
    private let gate = Gate()
    private let log = FetchLog()

    private func store(maxPerHost: Int = 2, maxRunning: Int = 6, fails: Bool = false, cache: URL? = nil) -> InfoStore {
        InfoStore(cacheDirectory: cache, providers: [FakeProvider(gate: gate, log: log, fails: fails)],
                  maxPerHost: maxPerHost, maxRunning: maxRunning)
    }

    private func image(_ name: String, host: String = "a.example") -> Key {
        .image(URL(string: "https://\(host)/\(name).jpg")!)
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    @Test func manyNeedsForOneKeyMakeOneFetch() async {
        let store = store()
        for _ in 0..<3 { store.need(image("a")) }
        #expect(store.queue.running.count + store.queue.pending.count == 1)
        await gate.open()
        #expect(await eventually { store.facts[image("a")] != nil })
        #expect(await log.keys.count == 1)
    }

    @Test func atMostTwoAtATimePerHost() {
        let store = store()
        for n in 0..<5 { store.need(image("\(n)")) }
        #expect(store.queue.running.count == 2)
        #expect(store.queue.pending.count == 3)
        store.need(image("x", host: "b.example"))
        #expect(store.queue.running.count == 3)
    }

    @Test func visibleNeedsGoFirst() async {
        let store = store(maxRunning: 1)
        store.need(image("first"), priority: .prefetch)
        store.need(image("later"), priority: .prefetch)
        store.need(image("seen"), priority: .visible)
        await gate.open()
        #expect(await eventually { store.facts.count == 3 })
        #expect(await log.keys == [image("first"), image("seen"), image("later")])
    }

    @Test func aWithdrawnNeedLeavesTheQueue() {
        let store = store(maxRunning: 1)
        store.need(image("busy"))
        let row = UUID()
        store.need(image("row"), owner: row)
        #expect(store.queue.pending[image("row")] != nil)
        store.release(image("row"), owner: row)
        #expect(store.queue.pending[image("row")] == nil)
    }

    @Test func aFreshFactIsNotAskedAgainAStaleOneIs() {
        let store = store()
        let key = Key.channels(source: URL(string: "https://bandcamp.com/radio")!, exclude: [])
        store.put(key, .channels([]))
        store.need(key)
        #expect(store.queue.pending.isEmpty && store.queue.running.isEmpty)
        let later = Date().addingTimeInterval(2 * 3600)
        store.now = { later }
        store.need(key)
        #expect(store.queue.running.contains(key))
    }

    @Test func websitesSurviveARestartInTheExcludedCache() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "skala-test-\(UUID().uuidString)")
        let stream = try #require(URL(string: "https://dispatcher.rndfnk.com/rbb/radioeins/live/mp3/128/stream.mp3"))
        let first = store(cache: folder)
        first.put(.website(stream), .website(URL(string: "https://www.radioeins.de")))
        let second = store(cache: folder)
        #expect(second.website(stream)?.absoluteString == "https://www.radioeins.de")
        #expect(second.isFresh(.website(stream)))
        let excluded = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)
    }

    @Test func recordingsAndUnknownTracksSurviveARestart() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "skala-test-\(UUID().uuidString)")
        let found = NowPlaying(kind: .track, text: "Can't look away", artist: "Seafret")
        let unknown = NowPlaying(kind: .track, text: "Nowhere", artist: "Nobody")
        let first = store(cache: folder)
        let cover = URL(string: "https://example.org/600x600bb.jpg")
        first.put(.recording(artist: "Seafret", title: "Can't look away"),
                  .recording(Recording(artist: "Seafret", title: "Can't Look Away", artwork: cover, catalogue: "iTunes"), until: nil))
        first.put(.recording(artist: "Nobody", title: "Nowhere"), .recording(nil, until: nil))
        let busy = Date().addingTimeInterval(RecordingProvider.retryAfterFailure)
        first.put(.recording(artist: "Busy", title: "Day"), .recording(nil, until: busy))
        let second = store(cache: folder)
        #expect(second.cover(of: found) == cover)
        #expect(second.isFresh(.recording(artist: "Nobody", title: "Nowhere")))
        #expect(second.cover(of: unknown) == nil)
        // An unknown while a catalogue was busy holds a day, also after a restart.
        #expect(second.isFresh(.recording(artist: "Busy", title: "Day")))
        second.now = { busy.addingTimeInterval(1) }
        #expect(!second.isFresh(.recording(artist: "Busy", title: "Day")))
        #expect(second.isFresh(.recording(artist: "Nobody", title: "Nowhere")))
    }

    @Test func aNearMatchCountsOnlyAboveTheThreshold() {
        let store = store()
        let near = NowPlaying(kind: .track, text: "Sing About Me, I'm Dying Thirst", artist: "Kendrick Lamar")
        let far = NowPlaying(kind: .track, text: "Song", artist: "Someone")
        let cover = URL(string: "https://example.org/c.jpg")
        store.put(.recording(artist: "Kendrick Lamar", title: "Sing About Me, I'm Dying Thirst"),
                  .recording(Recording(artist: "Kendrick Lamar", title: "Sing About Me, I'm Dying of Thirst", artwork: cover, catalogue: "iTunes", score: 0.9), until: nil))
        store.put(.recording(artist: "Someone", title: "Song"),
                  .recording(Recording(artist: "Someone", title: "Songs", artwork: cover, catalogue: "iTunes", score: 0.7), until: nil))
        #expect(Preferences.matchThreshold == Match.defaultThreshold)
        #expect(store.cover(of: near) == cover)
        #expect(store.cover(of: far) == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKALA_LIVE"] == "1"))
    func liveWebsiteAndImageThroughTheRealProviders() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "skala-live-\(UUID().uuidString)")
        let store = InfoStore(cacheDirectory: folder)
        let stream = try #require(URL(string: "https://dispatcher.rndfnk.com/rbb/radioeins/live/mp3/128/stream.mp3"))
        let cover = try #require(URL(string: "https://f4.bcbits.com/img/a1380143645_10.jpg"))
        store.need(.website(stream), priority: .playing)
        store.need(.image(cover))
        #expect(await eventually { store.website(stream) != nil && store.image(cover) != nil })
        #expect(store.website(stream)?.host() == "www.radioeins.de")
        #expect((store.image(cover)?.size.width ?? 0) > 100)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "facts.json").path))
        print("live:", store.website(stream)?.absoluteString ?? "-", store.image(cover)?.size ?? .zero)
    }

    @Test func aWatchedNeedIsAskedAgainWhenItsFactExpires() async throws {
        let store = store()
        let stream = try #require(URL(string: "https://dispatcher.rndfnk.com/rbb/radioeins/live/mp3/128/stream.mp3"))
        await gate.open()
        store.watch(.nowPlaying(stream))
        // The fake fact expires after 1.2 s; the store asks again by itself.
        #expect(await eventually { store.nowPlaying(stream) != nil })
        try await Task.sleep(for: .seconds(2.5))
        #expect(await log.keys.filter { $0 == .nowPlaying(stream) }.count >= 2)
        store.unwatch(.nowPlaying(stream))
        // A fetch that started just before the unwatch still finishes; then nothing more.
        try await Task.sleep(for: .seconds(0.5))
        let asked = await log.keys.count
        try await Task.sleep(for: .seconds(2))
        #expect(await log.keys.count == asked)
    }

    @Test func aFailureIsReportedAndRetriedLater() async {
        let store = store(fails: true)
        store.need(image("broken"))
        await gate.open()
        #expect(await eventually { store.problems[image("broken")] != nil })
        let retry = store.queue.pending[image("broken")]
        #expect(retry?.attempts == 1)
        #expect((retry?.notBefore ?? .distantPast) > Date())
    }
}
