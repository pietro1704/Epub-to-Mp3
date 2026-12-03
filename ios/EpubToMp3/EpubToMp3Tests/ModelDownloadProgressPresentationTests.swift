import XCTest
@testable import EpubToMp3

final class ModelDownloadProgressPresentationTests: XCTestCase {
    private func event(_ stage: SpeechModelInstallEvent.Stage, done: UInt64, speed: Double?, eta: Double?) -> SpeechModelInstallEvent {
        SpeechModelInstallEvent(sequence: 1, operationID: "op", modelID: "m", stage: stage, artifactIndex: 0,
                                bytesCompleted: done, bytesTotal: 100, failure: nil,
                                bytesPerSecond: speed, etaSeconds: eta)
    }

    func testShowsFractionSpeedAndEta() {
        let value = ModelDownloadProgressPresentation(event: event(.downloading, done: 40, speed: 2_000_000, eta: 75))
        XCTAssertEqual(value.fraction, 0.4, accuracy: 0.001)
        XCTAssertTrue(value.status.contains("40%"))
        XCTAssertTrue(value.status.contains(ByteCountFormatter.string(fromByteCount: 2_000_000, countStyle: .file)))
        XCTAssertTrue(value.status.contains(ModelDownloadProgressPresentation.duration(75)))
    }

    func testBeforeFirstSpeedSampleOnlyPercentIsShown() {
        let value = ModelDownloadProgressPresentation(event: event(.downloading, done: 5, speed: nil, eta: nil))
        XCTAssertTrue(value.status.contains("5%"))
        XCTAssertFalse(value.status.contains("/s"))
    }

    func testNoEventIsPreparing() {
        let value = ModelDownloadProgressPresentation(event: nil)
        XCTAssertEqual(value.fraction, 0)
        XCTAssertEqual(value.status, L10n.string("tts.missingVoice.progress.preparing"))
    }

    func testEventDecodesSpeedFromRust() throws {
        let json = #"{"sequence":2,"operation_id":"o","model_id":"m","stage":"downloading","artifact_index":0,"bytes_completed":1,"bytes_total":2,"bytes_per_second":3.5,"eta_seconds":4.5,"failure":null}"#
        let decoded = try JSONDecoder().decode(SpeechModelInstallEvent.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.bytesPerSecond, 3.5)
        XCTAssertEqual(decoded.etaSeconds, 4.5)
    }
}
