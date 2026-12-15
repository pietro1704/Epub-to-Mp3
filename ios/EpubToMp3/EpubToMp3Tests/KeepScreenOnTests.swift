import XCTest
@testable import EpubToMp3

/// KEEP-SCREEN-ON-SETTING-20261214: the screen is held only with the setting on, in an open
/// reader, in the foreground.
@MainActor
final class KeepScreenOnTests: XCTestCase {
    private final class Reader {}

    func testHoldsOnlyWithSettingOnReaderOpenAndForeground() {
        var holds: [Bool] = []
        let keeper = KeepScreenOn { holds.append($0) }
        let first = Reader()
        let second = Reader()
        keeper.foreground = true
        keeper.readerAppeared(first)
        XCTAssertEqual(holds, [], "off by default")
        keeper.enabled = true
        XCTAssertEqual(holds, [true])
        keeper.readerAppeared(second)
        keeper.readerDisappeared(first)
        XCTAssertEqual(holds, [true], "a replacing reader keeps the hold")
        keeper.foreground = false
        keeper.foreground = true
        keeper.readerDisappeared(second)
        XCTAssertEqual(holds, [true, false, true, false])
    }

    func testSettingIsOffByDefaultAndPersists() throws {
        let suite = "KeepScreenOnTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(AppSettings(defaults: defaults).keepScreenOn)
        AppSettings(defaults: defaults).keepScreenOn = true
        XCTAssertTrue(AppSettings(defaults: defaults).keepScreenOn)
    }
}
