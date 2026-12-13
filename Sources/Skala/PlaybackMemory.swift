import Foundation

/// Remembers the play position of each on-demand show, and which shows are
/// finished (design note D3). Keys are the stable ids from Playable.id.
nonisolated enum PlaybackMemory {
    private static let positionsKey = "onDemandPositions"
    private static let finishedKey = "onDemandFinished"
    private static var defaults: UserDefaults { .standard }

    static func position(for id: String) -> TimeInterval? {
        (defaults.dictionary(forKey: positionsKey) as? [String: Double])?[id]
    }

    static func setPosition(_ seconds: TimeInterval?, for id: String) {
        var positions = defaults.dictionary(forKey: positionsKey) as? [String: Double] ?? [:]
        positions[id] = seconds
        defaults.set(positions, forKey: positionsKey)
    }

    static func isFinished(_ id: String) -> Bool {
        defaults.stringArray(forKey: finishedKey)?.contains(id) ?? false
    }

    /// For "previous" across items: the item counts as unheard again and starts at the beginning.
    static func unmarkFinished(_ id: String) {
        var finished = defaults.stringArray(forKey: finishedKey) ?? []
        finished.removeAll { $0 == id }
        defaults.set(finished, forKey: finishedKey)
        setPosition(nil, for: id)
    }

    static func markFinished(_ id: String) {
        var finished = defaults.stringArray(forKey: finishedKey) ?? []
        guard !finished.contains(id) else { return }
        finished.append(id)
        defaults.set(finished, forKey: finishedKey)
        setPosition(nil, for: id)
    }
}
