import Foundation
import CryptoKit

/// Stable book identity shared by library imports and conversion output ownership.
enum BookContentIdentity {
    private static let hashed = PathCounter()

    /// Full-file hashes taken for `url` in this process (test seam for the one-parse contract).
    static func computeCount(for url: URL) -> Int { hashed.count(for: url) }

    static func hash(of url: URL) throws -> String {
        hashed.record(url)
        let data = try Data(contentsOf: url, options: [.alwaysMapped])
        var hasher = SHA256()
        hasher.update(data: data)
        let digest = hasher.finalize()
        return digest.compactMap { String(format: "%02x", $0) }.joined().prefix(32).description
    }
}
