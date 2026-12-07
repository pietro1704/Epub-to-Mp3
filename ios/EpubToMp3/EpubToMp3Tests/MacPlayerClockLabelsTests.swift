import XCTest
@testable import EpubToMp3

/// The iPhone and macOS players share these labels, with the true minus sign (U+2212).
/// MAC-16E-PARITY-AUDIT: the macOS full player shows the same elapsed and remaining
/// labels as the iPhone 16e: remaining time is rate adjusted and an estimated
/// chapter length or approximate position is marked with "≈".
final class MacPlayerClockLabelsTests: XCTestCase {
    func testRemainingTimeIsRateAdjustedAndEstimatesAreMarked() {
        XCTAssertEqual(PlaybackClockLabels.remaining(duration: 200, position: 100, rate: 2, isEstimated: false), "−0:50")
        XCTAssertEqual(PlaybackClockLabels.remaining(duration: 200, position: 100, rate: 1, isEstimated: true), "≈ −1:40")
        XCTAssertEqual(PlaybackClockLabels.remaining(duration: 0, position: 0, rate: 1, isEstimated: false), "—")
        XCTAssertEqual(PlaybackClockLabels.elapsed(seconds: 65, isApproximate: true), "≈ 1:05")
        XCTAssertEqual(PlaybackClockLabels.elapsed(seconds: 3725, isApproximate: false), "1:02:05")
    }
}
