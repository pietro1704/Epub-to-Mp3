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
        XCTAssertEqual(AppSettings(defaults: defaults).resumeRewindSeconds(.long), 60, "The choice is kept")
    }

    func testSettingsOfferConverterCoreChoices() {
        let options = PlaybackResumeRewind.embedded
        XCTAssertEqual(options.options, [0, 5, 10, 15, 30, 60])
        XCTAssertEqual(AppSettings(defaults: defaults).resumeRewindSeconds(.short), 10)
        XCTAssertEqual(AppSettings(defaults: defaults).resumeRewindSeconds(.long), 30)
        XCTAssertEqual(options.microOptions, [0, 1, 2, 3, 5])
        XCTAssertEqual(AppSettings(defaults: defaults).resumeRewindSeconds(.micro), 2)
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

    // RESUME-REWIND-PER-BOOK: a relaunch saves the paused book again where the last playing save left it (15 s
    // before what was heard). That save keeps what was already stepped back: a long pause rewinds 30 s in all, not 45.
    func testAPausedSaveAtTheSamePlaceKeepsWhatThePlayingSaveSteppedBack() {
        let now = Date()
        let heard = now.addingTimeInterval(-2 * 86_400)
        let markers = ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults))
        markers.save(jobId: "book", chapterIndex: 0, position: 85, wasPlaying: true, now: heard)
        markers.save(jobId: "book", chapterIndex: 0, position: 85, now: heard.addingTimeInterval(60))
        XCTAssertEqual(resumeStore().rewindOnResume(jobId: "book", chapterIndex: 0, positionSeconds: 85, now: now), 15)
    }

    /// converter-core decides whether the player sits away from the saved place; this side only reports both.
    func testTheRuleReceivesTheSavedPlaceInsteadOfASwiftComparison() throws {
        let resume = ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults))
        resume.save(jobId: "book", chapterIndex: 0, position: 40, heard: true)
        var request = Data()
        let store = PlaybackResumeStore(store: resume, location: ReaderLocation(defaults: defaults), rewind: {
            request = $0
            return Data(#"{"rewindSeconds":0}"#.utf8)
        })
        _ = store.rewindOnResume(jobId: "book", chapterIndex: 0, positionSeconds: 120)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: request) as? [String: Any])
        XCTAssertEqual(sent["savedPositionSeconds"] as? Double, 40)
        XCTAssertEqual(sent["positionSeconds"] as? Double, 120)
        XCTAssertEqual(sent["movedAfterPause"] as? Bool, false, "Only a move recorded by a save is flagged here")
    }

    // RESUME-REWIND-PER-BOOK: a brief pause (under 5 minutes) steps back 2 s, unless the listener moved while paused.
    func testNoPauseRewindsAfterTheListenerMoved() {
        let now = Date()
        let markers = ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults))
        markers.save(jobId: "book", chapterIndex: 0, position: 100, heard: true, now: now.addingTimeInterval(-60))
        XCTAssertEqual(resumeStore().rewindOnResume(jobId: "book", chapterIndex: 0, positionSeconds: 100, now: now), 2)
        markers.save(jobId: "book", chapterIndex: 0, position: 70, now: now.addingTimeInterval(-30))
        XCTAssertEqual(resumeStore().rewindOnResume(jobId: "book", chapterIndex: 0, positionSeconds: 70, now: now), 0,
                       "A place picked while paused plays from there")
        XCTAssertEqual(resumeStore().rewindOnResume(jobId: "book", chapterIndex: 0, positionSeconds: 40, now: now), 0,
                       "So does a place the player moved to without a save")

        markers.save(jobId: "book", chapterIndex: 0, position: 100, heard: true, now: now.addingTimeInterval(-600))
        markers.save(jobId: "book", chapterIndex: 0, position: 70, now: now.addingTimeInterval(-30))
        XCTAssertEqual(resumeStore().rewindOnResume(jobId: "book", chapterIndex: 0, positionSeconds: 70, now: now), 0,
                       "A chosen place plays exactly from there, whatever the pause length")
    }

    // RESUME-REWIND-PER-BOOK (Pietro 2026-12-07): each book may use its own rewinds; without them it follows Settings.
    func testABookUsesItsOwnRewindsAndOtherBooksFollowTheSettings() {
        let now = Date()
        let settings = AppSettings(defaults: defaults)
        settings.resumeRewindLongSeconds = 15
        let books = BookResumeRewindOverrides(defaults: defaults)
        books.set(60, .long, bookID: "b1")
        books.set(0, .micro, bookID: "b1")
        let markers = ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults))
        markers.save(jobId: "book", chapterIndex: 0, position: 100, heard: true, now: now.addingTimeInterval(-2 * 86_400))
        func rewind(_ bookID: String?) -> TimeInterval {
            resumeStore().rewindOnResume(jobId: "book", chapterIndex: 0, positionSeconds: 100, bookID: bookID, now: now)
        }
        XCTAssertEqual(rewind("b1"), 60, "The book's own long-pause rewind")
        XCTAssertEqual(rewind("b2"), 15, "Another book uses the setting")
        XCTAssertEqual(rewind(nil), 15)
        books.set(nil, .long, bookID: "b1")
        XCTAssertEqual(rewind("b1"), 15, "Use default")

        markers.save(jobId: "book", chapterIndex: 0, position: 100, heard: true, now: now.addingTimeInterval(-60))
        XCTAssertEqual(rewind("b1"), 0, "The book turned the brief-pause rewind off")
        XCTAssertEqual(rewind("b2"), 2)
        settings.setResumeRewindSeconds(3, for: .micro)
        XCTAssertEqual(rewind("b2"), 3)

        books.remove(bookID: "b1")
        XCTAssertNil(books.seconds(.micro, bookID: "b1"), "Removing the book forgets its rewinds")
    }

    func testTheOpenBookOffersUseDefaultFirst() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertNil(settings.bookResumeRewindSeconds(.micro), "No book is open")
        settings.enterBookScope("b1")
        defer { settings.leaveBookScope() }
        let options = settings.bookResumeRewindOptions(.micro)
        XCTAssertEqual(options.map(\.1), [nil, 0, 1, 2, 3, 5])
        let useDefault = L10n.string("readerSettings.resumeRewindDefault", PlaybackResumeRewind.label(seconds: 2))
        XCTAssertEqual(options.first?.0, useDefault)
        XCTAssertEqual(settings.bookResumeRewindLabel(.micro), useDefault)
        XCTAssertEqual(settings.bookResumeRewindOptions(.long).map(\.1), [nil, 0, 5, 10, 15, 30, 60])
        settings.setBookResumeRewindSeconds(5, for: .micro)
        XCTAssertEqual(settings.bookResumeRewindLabel(.micro), PlaybackResumeRewind.label(seconds: 5))
        XCTAssertEqual(BookResumeRewindOverrides(defaults: defaults).seconds(.micro, bookID: "b1"), 5)
        XCTAssertNil(BookResumeRewindOverrides(defaults: defaults).seconds(.micro, bookID: "b2"))
    }

    #if os(iOS)
    func testTheReaderSettingsSheetShowsTheBookRewindsInPlayback() throws {
        let settings = AppSettings(defaults: defaults)
        let sheet = ReaderSettingsScreenController(settings: settings)
        sheet.loadViewIfNeeded()
        let playback = sheet.numberOfSections(in: sheet.tableView) - 1
        XCTAssertEqual(sheet.tableView(sheet.tableView, numberOfRowsInSection: playback), 1, "No book, no book rewinds")
        settings.enterBookScope("b1")
        defer { settings.leaveBookScope() }
        XCTAssertEqual(sheet.tableView(sheet.tableView, numberOfRowsInSection: playback), 4)
        sheet.tableView.reloadData()
        for (row, length) in PlaybackResumeRewind.Length.allCases.enumerated() {
            let cell = sheet.tableView(sheet.tableView, cellForRowAt: IndexPath(row: row + 1, section: playback))
            XCTAssertEqual(cell.accessibilityIdentifier, "reader.settings.resumeRewind." + length.rawValue)
            let content = try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
            XCTAssertEqual(content.text, L10n.string(length.titleKey))
            XCTAssertEqual(content.secondaryText, settings.bookResumeRewindDefaultLabel(length))
        }
    }
    #endif

    private func resumeStore() -> PlaybackResumeStore {
        PlaybackResumeStore(store: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)),
                            location: ReaderLocation(defaults: defaults))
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
