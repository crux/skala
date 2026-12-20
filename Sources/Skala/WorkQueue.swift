import Foundation
import os

/// The work queue of the augmentation (design note, A3). It takes needs from
/// the store and hands them to the provider that can fill them:
///
/// - one job per key, however many displays ask (no duplicates)
/// - the highest priority first, then the oldest need
/// - at most `maxPerHost` requests at a time per host, `maxRunning` in total
/// - a need that nobody holds any more leaves the queue before it starts
/// - a failed fetch tries again twice, after 10 and 20 seconds
final class WorkQueue {
    struct Job {
        var priority: Priority
        var owners: Set<UUID>
        /// True when at least one need came without an owner; such a need is never withdrawn.
        var anonymous: Bool
        var attempts = 0
        var notBefore = Date.distantPast
        let order: Int
    }

    weak var store: InfoStore?
    private(set) var pending: [Key: Job] = [:]
    private(set) var running: Set<Key> = []
    private var perHost: [String: Int] = [:]
    private var order = 0
    private let providers: [any Provider]
    private let maxPerHost: Int
    private let maxRunning: Int
    private let log = Logger(subsystem: Log.subsystem, category: "queue")

    init(providers: [any Provider], maxPerHost: Int, maxRunning: Int) {
        self.providers = providers
        self.maxPerHost = maxPerHost
        self.maxRunning = maxRunning
    }

    func submit(_ key: Key, priority: Priority, owner: UUID?) {
        guard !running.contains(key) else { return }
        if var job = pending[key] {
            job.priority = min(job.priority, priority)
            if let owner { job.owners.insert(owner) } else { job.anonymous = true }
            pending[key] = job
        } else {
            order += 1
            pending[key] = Job(priority: priority, owners: owner.map { [$0] } ?? [], anonymous: owner == nil, order: order)
        }
        pump()
    }

    func canProvide(_ key: Key) -> Bool {
        providers.contains { $0.provides(key) }
    }

    /// The host that the provider for this key contacts, for the limit per host.
    private func host(of key: Key) -> String {
        providers.first { $0.provides(key) }?.host(for: key) ?? key.host
    }

    func release(_ key: Key, owner: UUID) {
        guard var job = pending[key] else { return }
        job.owners.remove(owner)
        pending[key] = job.owners.isEmpty && !job.anonymous ? nil : job
    }

    private func pump() {
        let now = Date()
        let ready = pending
            .filter { $0.value.notBefore <= now }
            .sorted { ($0.value.priority, $0.value.order) < ($1.value.priority, $1.value.order) }
        for (key, _) in ready {
            guard running.count < maxRunning else { break }
            guard perHost[host(of: key), default: 0] < maxPerHost else { continue }
            start(key)
        }
    }

    private func start(_ key: Key) {
        guard let job = pending.removeValue(forKey: key) else { return }
        guard let provider = providers.first(where: { $0.provides(key) }) else {
            store?.fail(key, "nothing provides this")
            return
        }
        running.insert(key)
        perHost[host(of: key), default: 0] += 1
        Task { [weak self] in
            let result: Result<Fact, any Error>
            do {
                result = .success(try await provider.fetch(key))
            } catch {
                result = .failure(error)
            }
            self?.finish(key, job: job, result: result)
        }
    }

    private func finish(_ key: Key, job: Job, result: Result<Fact, any Error>) {
        running.remove(key)
        perHost[host(of: key), default: 1] -= 1
        switch result {
        case .success(let fact):
            store?.put(key, fact)
        case .failure(let error):
            store?.fail(key, error.localizedDescription)
            if job.attempts < 2 {
                let delay = 10.0 * Double(job.attempts + 1)
                var retry = job
                retry.attempts += 1
                retry.notBefore = Date().addingTimeInterval(delay)
                if let newer = pending[key] {
                    retry.priority = min(retry.priority, newer.priority)
                    retry.owners.formUnion(newer.owners)
                    retry.anonymous = retry.anonymous || newer.anonymous
                }
                pending[key] = retry
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    self?.pump()
                }
            }
        }
        pump()
    }
}
