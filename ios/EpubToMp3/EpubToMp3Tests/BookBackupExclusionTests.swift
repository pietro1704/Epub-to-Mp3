import XCTest
@testable import EpubToMp3

/// Only books, positions and settings are backed up: a book can opt out of the iCloud backup, and generated
/// audio and speech models never enter it. converter-core owns what is stored (SharedContractsTests binds it).
final class BookBackupExclusionTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func book() -> BookEntity {
        BookEntity(id: "a", title: "A", bookmark: Data([1]), displayFilename: "a.epub", addedAt: Date(timeIntervalSince1970: 1))
    }

    func testChoosingToExcludeAFileKeepsItOutOfTheBackupAndStoresTheCoreMetadata() throws {
        let file = root.appendingPathComponent("a.epub")
        try Data([1, 2, 3]).write(to: file)
        let policy = BookBackupExclusion()

        let excluded = try policy.apply(true, to: book(), file: file)
        XCTAssertEqual(excluded.excludedFromBackup, true)
        XCTAssertTrue(BookBackupExclusion.isExcluded(file))

        let included = try policy.apply(false, to: excluded, file: file)
        XCTAssertNil(included.excludedFromBackup, "A book included in the backup carries no flag.")
        XCTAssertFalse(BookBackupExclusion.isExcluded(file))
    }

    func testHeavyFoldersAreExcludedFromTheBackup() throws {
        let audio = root.appendingPathComponent("LocalAudioArtifacts", isDirectory: true)
        let models = root.appendingPathComponent("TTSModels", isDirectory: true)
        try BookBackupExclusion.excludeHeavyStorage([audio, models])
        XCTAssertTrue(BookBackupExclusion.isExcluded(audio))
        XCTAssertTrue(BookBackupExclusion.isExcluded(models))
        XCTAssertTrue(BookBackupExclusion.heavyDirectories().map(\.lastPathComponent).contains("LocalAudioArtifacts"))
        XCTAssertTrue(BookBackupExclusion.heavyDirectories().map(\.lastPathComponent).contains("TTSModels"))
    }
}
