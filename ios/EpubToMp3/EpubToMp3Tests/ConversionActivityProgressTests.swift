import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

/// Live Activity payload: percent and ETA shown on the Lock Screen and in the Dynamic Island.
final class ConversionActivityProgressTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testPercentIsAWholeNumberCappedBelowOneHundredUntilCompleted() {
        XCTAssertEqual(ConversionActivityProgress(chaptersDone: 0, chaptersTotal: 4, progressPercent: 41.9).percentValue, 41)
        XCTAssertEqual(ConversionActivityProgress(chaptersDone: 0, chaptersTotal: 4, progressPercent: 100).percentValue, 99)
        XCTAssertEqual(ConversionActivityProgress(chaptersDone: 4, chaptersTotal: 4, phase: .completed).percentValue, 100)
        XCTAssertEqual(ConversionActivityProgress(chaptersDone: 1, chaptersTotal: 4).percentValue, 25)
        XCTAssertEqual(ConversionActivityProgress(chaptersDone: 0, chaptersTotal: 0).percentValue, 0)
    }

    func testRemainingTimeComesFromTheEstimatedEndAndNeverGoesNegative() {
        var state = ConversionActivityProgress(chaptersDone: 1, chaptersTotal: 4, progressPercent: 25)
        XCTAssertNil(state.remaining(at: now))
        state.estimatedEnd = now.addingTimeInterval(600)
        XCTAssertEqual(state.remaining(at: now), 600)
        XCTAssertNil(state.remaining(at: now.addingTimeInterval(601)), "A passed estimate is not shown")
        state.phase = .completed
        XCTAssertNil(state.remaining(at: now), "A finished conversion shows no countdown")
    }

    func testEstimateIsDroppedWhenRustHasNoRate() {
        let end = ConversionActivityProgress.estimatedEnd(etaSeconds: nil, now: now)
        XCTAssertNil(end)
        XCTAssertNil(ConversionActivityProgress.estimatedEnd(etaSeconds: .infinity, now: now))
        XCTAssertNil(ConversionActivityProgress.estimatedEnd(etaSeconds: 0, now: now))
        XCTAssertEqual(ConversionActivityProgress.estimatedEnd(etaSeconds: 90, now: now), now.addingTimeInterval(90))
    }

    func testLegacyPayloadWithoutEstimateStillDecodes() throws {
        let legacy = Data(#"{"chaptersDone":2,"chaptersTotal":8,"progressPercent":30}"#.utf8)
        let state = try JSONDecoder().decode(ConversionActivityProgress.self, from: legacy)
        XCTAssertNil(state.estimatedEnd)
        XCTAssertEqual(state.percentValue, 30)
    }

    func testUpdateBudgetPublishesOnlyMeaningfulChanges() {
        var previous = ConversionActivityProgress(chaptersDone: 1, chaptersTotal: 4, progressPercent: 25.2)
        previous.estimatedEnd = now.addingTimeInterval(600)
        var same = previous
        same.progressPercent = 25.8
        same.estimatedEnd = now.addingTimeInterval(612)
        XCTAssertFalse(same.shouldPublish(after: previous, secondsSinceLast: 60), "Same percent, ETA within a minute: the system timer keeps counting")
        var next = previous
        next.progressPercent = 26.1
        XCTAssertFalse(next.shouldPublish(after: previous, secondsSinceLast: 2), "At most one update every few seconds")
        XCTAssertTrue(next.shouldPublish(after: previous, secondsSinceLast: 6))
        var shifted = previous
        shifted.estimatedEnd = now.addingTimeInterval(900)
        XCTAssertTrue(shifted.shouldPublish(after: previous, secondsSinceLast: 30), "A large ETA shift is published")
        var phase = previous
        phase.phase = .paused
        XCTAssertTrue(phase.shouldPublish(after: previous, secondsSinceLast: 0), "A phase change is always published")
    }

    func testPausedPhaseIsNotTerminalAndHasItsOwnLabel() {
        XCTAssertFalse(ConversionActivityPhase.paused.isTerminal)
        XCTAssertEqual(ConversionActivityProgress(chaptersDone: 0, chaptersTotal: 0, phase: .paused).statusLocalizationKey, "liveActivity.paused")
    }
}
