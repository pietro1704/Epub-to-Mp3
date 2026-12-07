import XCTest
@testable import EpubToMp3

/// RESUME-REWIND-AFTER-PAUSE (Pietro 2026-12-07): a book resumed after a short (5 min) or long (1 day) pause
/// steps back by the user's setting, measured from when that book was last heard. converter-core decides.
@MainActor
final class PlaybackResumeRewindTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "ResumeRewind.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testThePauseTimeIsWhenTheBookWasLastHeardNotTheLastSave() throws {
        let store = ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults))
        let heard = Date(timeIntervalSince1970: 1_000)
        store.save(jobId: "book", chapterIndex: 2, position: 100, wasPlaying: true, now: heard)
        store.save(jobId: "book", chapterIndex: 2, position: 115, now: heard.addingTimeInterval(3_600))
        XCTAssertEqual(store.marker(jobId: "book", chapterIndex: 2)?.heardAt, heard,
                       "Saving a paused book (backgrounding, closing the reader) keeps its pause time")
        let paused = heard.addingTimeInterval(7_200)
        store.save(jobId: "book", chapterIndex: 2, position: 120, heard: true, now: paused)
        XCTAssertEqual(store.marker(jobId: "book", chapterIndex: 2)?.heardAt, paused, "A pause marks the book heard")

        let reopened = ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults))
        XCTAssertEqual(reopened.marker(jobId: "book", chapterIndex: 2)?.heardAt, paused, "It survives a relaunch")

        let legacy = Data(#"{"jobId":"old","chapterIndex":0,"positionSeconds":5,"updatedAt":0}"#.utf8)
        let marker = try JSONDecoder().decode(ResumeMarker.self, from: legacy)
        XCTAssertEqual(marker.heardAt, marker.updatedAt, "A marker saved before this change uses its save time")
    }

    /// With the real converter-ffi.
    func testAShortOrLongPauseStepsBackInsideTheChapter() {
        let now = Date()
        XCTAssertEqual(rewind(pausedFor: 60, at: 100, now: now), 2, "Under 5 minutes a micro pause steps back 2 s")
        XCTAssertEqual(rewind(pausedFor: 600, at: 100, now: now), 10, "Short pause default")
        XCTAssertEqual(rewind(pausedFor: 2 * 86_400, at: 100, now: now), 30, "Long pause default")
        XCTAssertEqual(rewind(pausedFor: 2 * 86_400, at: 12, now: now), 12, "Never before the chapter start")
        XCTAssertEqual(rewind(pausedFor: 2 * 86_400, at: 100, wasPlaying: true, now: now), 15,
                       "A position saved while playing already resumes 15 s earlier")

        let settings = AppSettings(defaults: defaults)
        settings.resumeRewindLongSeconds = 60
        settings.resumeRewindShortSeconds = 0
        XCTAssertEqual(rewind(pausedFor: 2 * 86_400, at: 100, now: now), 60, "The user's long-pause choice")
        XCTAssertEqual(rewind(pausedFor: 600, at: 100, now: now), 0, "Off")
        XCTAssertEqual(AppSettings(defaults: defaults).resumeRewindSeconds(long: true), 60, "The choice is kept")
    }

    func testSettingsOfferConverterCoreChoices() {
        let options = PlaybackResumeRewind.embedded
        XCTAssertEqual(options.options, [0, 5, 10, 15, 30, 60])
        XCTAssertEqual(AppSettings(defaults: defaults).resumeRewindSeconds(long: false), 10)
        XCTAssertEqual(AppSettings(defaults: defaults).resumeRewindSeconds(long: true), 30)
        XCTAssertEqual(options.shortPauseSeconds, 300)
        XCTAssertEqual(options.longPauseSeconds, 86_400)
        XCTAssertEqual(PlaybackResumeRewind.label(seconds: 0), L10n.string("settings.resumeRewindOff"))
        XCTAssertEqual(PlaybackResumeRewind.label(seconds: 30), L10n.string("settings.seconds", 30))
    }

    func testWithoutConverterCoreAResumeDoesNotRewind() {
        struct Unavailable: Error {}
        let now = Date()
        ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults))
            .save(jobId: "book", chapterIndex: 0, position: 100, heard: true, now: now.addingTimeInterval(-86_400 * 3))
        let store = PlaybackResumeStore(store: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                        location: ReaderLocation(defaults: defaults), rewind: { _ in throw Unavailable() })
        XCTAssertEqual(store.rewindOnResume(jobId: "book", chapterIndex: 0, positionSeconds: 100, now: now), 0)
        XCTAssertEqual(PlaybackResumeRewind.options(call: { throw Unavailable() }), .unavailable)
    }

    private func rewind(pausedFor seconds: TimeInterval, at position: TimeInterval, wasPlaying: Bool = false,
                        now: Date) -> TimeInterval {
        let markers = ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults))
        markers.save(jobId: "book", chapterIndex: 0, position: position, wasPlaying: wasPlaying, heard: true,
                     now: now.addingTimeInterval(-seconds))
        let store = PlaybackResumeStore(store: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                                        location: ReaderLocation(defaults: defaults))
        return store.rewindOnResume(jobId: "book", chapterIndex: 0, positionSeconds: position, now: now)
    }
}
