import Foundation
import XCTest
@testable import EpubToMp3

/// DEVICE-LOGS-SWIFT-20261214: reader, player and failure events reach the on-device log.
@MainActor
final class DeviceLogTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeviceLogTests-\(UUID().uuidString)", isDirectory: true)
        XCTAssertTrue(DeviceLog.open(directory: directory))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func logged() throws -> String {
        DeviceLog.flush()
        return try String(contentsOf: directory.appendingPathComponent("device.log"), encoding: .utf8)
    }

    func testChapterChangeAndPageTurnAreLogged() throws {
        ReaderDocument().selectedChapter = 3
        DeviceLog.readerPage("fixture page 2 of 9")
        let log = try logged()
        XCTAssertTrue(log.contains("\"chapter\""), log)
        XCTAssertTrue(log.contains("fixture page 2 of 9"), log)
    }

    func testPlaybackFailureAndReportedErrorsAreLogged() throws {
        let suite = "DeviceLogTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
            .playbackItemFailed(isLastItem: true)
        AppErrorReporter.message("Primary voice failed", context: "Reader listening",
                                 destination: try XCTUnwrap(FileHandle(forWritingAtPath: "/dev/null")))
        let log = try logged()
        XCTAssertTrue(log.contains("itemFailed"), log)
        XCTAssertTrue(log.contains("Primary voice failed"), log)
    }
}
