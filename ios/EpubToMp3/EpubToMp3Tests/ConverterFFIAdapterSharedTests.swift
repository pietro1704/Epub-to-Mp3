import XCTest
@testable import EpubToMp3

/// Review item 12: production call sites share one adapter, so the dylib is probed, opened and bound once.
final class ConverterFFIAdapterSharedTests: XCTestCase {
    func testRepeatedProductionCallsLoadTheLibraryAtMostOnce() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ffi-shared-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ChapterNameStore(directory: directory)
        let before = ConverterFFIAdapter.defaultLoads.count

        _ = PlaybackAutoStart.defaultEnabled
        _ = PlaybackAutoStart.defaultEnabled
        _ = try? store.set(bookID: "synthetic", chapter: 1, name: "One")
        _ = try? store.set(bookID: "synthetic", chapter: 2, name: "Two")
        _ = store.names(bookID: "synthetic")
        _ = try ConverterFFIAdapter.shared.filenameCover(for: "synthetic.epub")
        _ = try ConverterFFIAdapter.shared.filenameCover(for: "synthetic.epub")

        XCTAssertLessThanOrEqual(ConverterFFIAdapter.defaultLoads.count - before, 1,
                                 "each call site built its own adapter (dlopen + symbol binding per call)")
    }
}
