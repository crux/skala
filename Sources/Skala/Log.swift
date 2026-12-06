import Foundation

/// Log with `log stream --predicate 'subsystem == "com.crux.skala"'`.
nonisolated enum Log {
    static let subsystem = Bundle.main.bundleIdentifier ?? "com.crux.skala"
}
