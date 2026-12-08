import Foundation

/// One content hash per unchanged source file.
///
/// A listening start asks for the book identity from several places (chapter map, coordinator, output
/// store). Each used to hash the whole file. The cache keys the hash by path and validates it against
/// the file's size, modification time and file number, so an edited or replaced file is hashed again.
/// A replacement that keeps size, mtime and file number goes unnoticed, the same trade-off the Rust
/// `BookSource` stamp makes.
final class SourceIdentityCache: @unchecked Sendable {
    static let shared = SourceIdentityCache()

    private struct Stamp: Equatable {
        let size: UInt64
        let modified: Date
        let fileNumber: UInt64
    }

    private let lock = NSLock()
    private var entries: [String: (stamp: Stamp, identity: String)] = [:]
    private let compute: @Sendable (URL) throws -> String
    private let capacity = 32

    init(compute: @escaping @Sendable (URL) throws -> String = { try BookContentIdentity.hash(of: $0) }) {
        self.compute = compute
    }

    func hash(of url: URL) throws -> String {
        let key = url.standardizedFileURL.path
        let before = try stamp(of: key)
        lock.lock()
        let cached = entries[key]
        lock.unlock()
        if let cached, cached.stamp == before { return cached.identity }
        let identity = try compute(url)
        // A file that changed while it was being read must not be remembered under the old stamp.
        guard try stamp(of: key) == before else { return identity }
        lock.lock()
        if entries.count >= capacity { entries.removeAll() }
        entries[key] = (before, identity)
        lock.unlock()
        return identity
    }

    private func stamp(of path: String) throws -> Stamp {
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        return Stamp(size: (attributes[.size] as? NSNumber)?.uint64Value ?? 0,
                     modified: (attributes[.modificationDate] as? Date) ?? .distantPast,
                     fileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0)
    }
}
