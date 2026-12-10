import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

final class ChapterPlaybackTimelineTests: XCTestCase {
    private func chapter(index: Int = 1, words: Int, speech: String? = nil) throws -> EbookFulltext.Chapter {
        var object: [String: Any] = ["index": index, "text": Array(repeating: "palavra", count: words).joined(separator: " ")]
        object["speechText"] = speech
        return try JSONDecoder().decode(EbookFulltext.Chapter.self,
            from: JSONSerialization.data(withJSONObject: object))
    }

    private func requireEmbeddedEstimate() throws {
        do {
            _ = try ChapterPlaybackTimeline.embeddedEstimate(Data("{\"chapters\":[]}".utf8))
        } catch {
            #if APP_FOUNDATION_HOST_TESTS
            throw XCTSkip("Requires built converter-ffi dylib (verified in macOS/iOS XCTest and SharedContractsTests)")
            #else
            throw error
            #endif
        }
    }

    func testEstimateUsesEntireChapterAndCanonicalSourceIndex() throws {
        try requireEmbeddedEstimate()
        let chapters = try [chapter(index: 1, words: 200), chapter(index: 4, words: 400)]
        XCTAssertEqual(ChapterPlaybackTimeline.estimates(for: chapters), [0: 60, 3: 120])
    }

    /// Review item 11: the estimate request carries word counts, never the chapter text.
    func testEstimateRequestCarriesWordCountsNotChapterText() throws {
        let marker = "palavrasintetica"
        let text = Array(repeating: marker, count: 5_000).joined(separator: " ")
        let chapter = try JSONDecoder().decode(EbookFulltext.Chapter.self,
            from: JSONSerialization.data(withJSONObject: ["index": 1, "text": text]))
        var requests: [Data] = []
        let estimates = ChapterPlaybackTimeline.estimates(for: [chapter]) { request in
            requests.append(request)
            return Data(#"{"seconds":[1500],"byIndex":{"0":1500}}"#.utf8)
        }
        XCTAssertEqual(estimates, [0: 1500])
        XCTAssertEqual(requests.count, 1)
        let body = try XCTUnwrap(requests.first)
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains(marker))
        XCTAssertLessThan(body.count, 128, "the request must not grow with the chapter text")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let entry = try XCTUnwrap((object["chapters"] as? [[String: Any]])?.first)
        XCTAssertNil(entry["text"])
        XCTAssertEqual(entry["words"] as? Int, 5_000)
        XCTAssertEqual(entry["index"] as? Int, 0)
    }

    func testSpeechPayloadIsUsedWhenItDiffersFromReaderText() throws {
        try requireEmbeddedEstimate()
        let value = try chapter(words: 200, speech: "nota de rodapé")
        XCTAssertEqual(ChapterPlaybackTimeline.estimate(for: value), 0.9, accuracy: 0.001)
    }

    func testEmptyTextChapterHasNoInventedDuration() throws {
        try requireEmbeddedEstimate()
        XCTAssertEqual(ChapterPlaybackTimeline.estimate(for: try chapter(words: 0)), 0)
    }

    func testIncompleteChapterKeepsItsWholeChapterEstimate() {
        let value = ChapterPlaybackTimeline(estimate: 600, confirmed: nil)
        XCTAssertEqual(value.duration, 600)
        XCTAssertTrue(value.isEstimated)
        XCTAssertEqual(value.remaining(position: 30, rate: 1), 570)
    }

    func testConfirmedDurationMayBeShorterThanTheEstimate() {
        let value = ChapterPlaybackTimeline(estimate: 600, confirmed: 420)
        XCTAssertEqual(value.duration, 420)
        XCTAssertFalse(value.isEstimated)
    }

    func testUnknownTotalIsNotPresentedAsDownloadedFragmentDuration() {
        let value = ChapterPlaybackTimeline(estimate: nil, confirmed: nil)
        XCTAssertEqual(value.duration, 0)
        XCTAssertFalse(value.isEstimated)
    }

    func testInvalidDurationsNeverReachTheSlider() {
        for invalid in [Double.nan, .infinity, -1, 0] {
            XCTAssertEqual(ChapterPlaybackTimeline(estimate: invalid, confirmed: invalid).duration, 0)
            XCTAssertEqual(ChapterPlaybackTimeline(estimate: 120, confirmed: invalid).duration, 120)
        }
    }

    func testRelativeSkipsCarryTheRemainderAcrossSparseChapterIndices() {
        let durations: [Int: Double] = [3: 40, 8: 40, 12: 40]
        for (seconds, following, forwardTime, preceding, backwardTime) in [
            (15.0, 8, 10.0, 8, 30.0),
            (30.0, 8, 25.0, 8, 15.0),
            (60.0, 12, 15.0, 3, 25.0)
        ] {
            XCTAssertEqual(ChapterPlaybackTimeline.resolveRelativePosition(
                chapter: 3, time: 35 + seconds, chapters: [3, 8, 12], duration: { durations[$0] }),
                .target(chapter: following, time: forwardTime))
            XCTAssertEqual(ChapterPlaybackTimeline.resolveRelativePosition(
                chapter: 12, time: 5 - seconds, chapters: [3, 8, 12], duration: { durations[$0] }),
                .target(chapter: preceding, time: backwardTime))
        }
        XCTAssertEqual(ChapterPlaybackTimeline.resolveRelativePosition(
            chapter: 3, time: 40, chapters: [3, 8, 12], duration: { durations[$0] }),
            .target(chapter: 8, time: 0))
        XCTAssertEqual(ChapterPlaybackTimeline.resolveRelativePosition(
            chapter: 3, time: -15, chapters: [3, 8, 12], duration: { durations[$0] }),
            .target(chapter: 3, time: 0))
        XCTAssertEqual(ChapterPlaybackTimeline.resolveRelativePosition(
            chapter: 12, time: 75, chapters: [3, 8, 12], duration: { durations[$0] }),
            .target(chapter: 12, time: 40))
    }

    func testUnconfirmedChapterEndCannotConsumeTheForwardOffset() {
        XCTAssertEqual(ChapterPlaybackTimeline.resolveRelativePosition(
            chapter: 3, time: 50, chapters: [3, 8], waitForForwardDuration: false, duration: { _ in nil }),
            .target(chapter: 3, time: 50))
        XCTAssertEqual(ChapterPlaybackTimeline.resolveRelativePosition(
            chapter: 8, time: -10, chapters: [3, 8], duration: { _ in nil }),
            .needsDuration(chapter: 3))
    }

    func testRemainingUsesWallTimeAtTheSelectedPlaybackRate() {
        let value = ChapterPlaybackTimeline(estimate: 600, confirmed: nil)
        XCTAssertEqual(value.remaining(position: 120, rate: 2), 240)
        XCTAssertEqual(value.remaining(position: 120, rate: 0.5), 960)
        XCTAssertEqual(value.remaining(position: 700, rate: 1), 0)
        XCTAssertEqual(value.remaining(position: -20, rate: 1), 600)
        XCTAssertEqual(value.remaining(position: .nan, rate: 1), 0)
        XCTAssertEqual(value.remaining(position: 0, rate: 0), 0)
    }

    #if !APP_FOUNDATION_HOST_TESTS
    func testTransportSampleKeepsNowPlayingAndInAppDurationIdentical() {
        let content = PlaybackTransportState.Content(
            generation: UUID(),
            job: nil,
            source: .streamingAudio,
            usesSegmentQueue: true,
            chapter: nil,
            chapterIndex: 0,
            streamingChapterIndex: 0,
            chapterTitle: "Opening",
            sentenceID: nil,
            isPlaying: true,
            isSeeking: false,
            hasPendingAutoplay: false,
            isConverting: true,
            conversionProgress: nil,
            firstChapterReady: false,
            firstSegmentReady: false,
            isChapterDurationEstimated: false,
            fallbackDurationSeconds: 180,
            isPositionApproximate: false,
            navigation: nil,
            rate: .x100,
            lastRouteChange: nil,
            coverArtData: nil,
            lastError: nil
        )
        let preSynthesis = PlaybackTransportState.Sample(
            content: content,
            clock: .init(positionSeconds: 0, durationSeconds: 0, sleepTimerRemaining: 0)
        )
        XCTAssertEqual(preSynthesis.effectiveDurationSeconds, 180)
        XCTAssertTrue(preSynthesis.isEffectiveDurationEstimated)
        XCTAssertEqual(preSynthesis.nowPlayingDurationSeconds, preSynthesis.effectiveDurationSeconds)

        let finalized = PlaybackTransportState.Sample(
            content: content,
            clock: .init(positionSeconds: 15, durationSeconds: 142, sleepTimerRemaining: 0)
        )
        XCTAssertEqual(finalized.effectiveDurationSeconds, 142)
        XCTAssertFalse(finalized.isEffectiveDurationEstimated)
        XCTAssertEqual(finalized.nowPlayingDurationSeconds, finalized.effectiveDurationSeconds)
    }
    #endif
}
