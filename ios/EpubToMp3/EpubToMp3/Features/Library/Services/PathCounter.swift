import Foundation

/// Counts events per file path. The seam tests use to prove how often a source was read or parsed.
final class PathCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    func record(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        counts[url.path, default: 0] += 1
    }

    func count(for url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return counts[url.path] ?? 0
    }
}
