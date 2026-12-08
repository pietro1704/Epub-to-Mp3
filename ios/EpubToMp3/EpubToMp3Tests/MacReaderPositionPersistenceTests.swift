#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// MACOS-READING-POSITION-PARITY (Pietro 2026-12-07): returning to a book sometimes opened its first chapter.
/// The reader wrote its defaults (chapter 0) over the saved position when it was left before the saved position was
/// applied (load failed or cancelled, journey over, nothing restored); the saved position must always survive.
@MainActor
final class MacReaderPositionPersistenceTests: XCTestCase {
    private var harness: NativeReaderTestHarness!

    override func setUpWithError() throws {
        harness = try NativeReaderTestHarness(chapters: (0..<10).map { NativeReaderTestHarness.chapter("Chapter \($0) text.", index: $0) })
        ReaderProgressStore.save(bookId: harness.id, chapterIndex: 7, offsetFraction: 0.4)
    }

    override func tearDown() {
        // The store has no removal; park the entry at the origin so other tests never see chapter 7.
        ReaderProgressStore.save(bookId: harness.id, chapterIndex: 0, offsetFraction: 0)
        harness = nil
    }

    private var saved: ReaderProgressStore.Entry? { ReaderProgressStore.read(bookId: harness.id) }

    func testLeavingBeforeTheSavedPositionWasAppliedKeepsIt() {
        harness.document.selectedChapter = 0
        harness.document.hasRestoredInitialPosition = false
        XCTAssertNil(harness.document.openJourney.activeBookOpenJourneyID)

        harness.text.persistReadingProgress()

        XCTAssertEqual(saved?.chapterIndex, 7, "A reader that restored nothing holds defaults, never the place the user stopped")
        XCTAssertEqual(saved?.offsetFraction ?? -1, 0.4, accuracy: 0.0001)
    }

    func testEveryPositionIsPersistedOnceTheReaderRestored() {
        harness.document.hasRestoredInitialPosition = true
        for chapter in [0, 1, 4, 9] {
            harness.document.selectedChapter = chapter
            harness.text.persistReadingProgress()
            XCTAssertEqual(saved?.chapterIndex, chapter, "chapter \(chapter) was not persisted")
        }
    }

    func testANewBookInAReusedReaderDoesNotInheritThePreviousChapter() {
        harness.document.selectedChapter = 9
        harness.document.hasRestoredInitialPosition = true

        harness.document.resetForNewBook()

        XCTAssertEqual(harness.document.selectedChapter, 0, "A reused reader must not open the new book at the old book chapter")
        XCTAssertFalse(harness.document.hasRestoredInitialPosition)
    }

    /// With the real converter-ffi.
    func testTheEmbeddedCoreRefusesAnUnrestoredWrite() {
        harness.positionPolicy = ReadingPositionPolicy()
        harness.document.selectedChapter = 0
        harness.document.hasRestoredInitialPosition = false

        harness.text.persistReadingProgress()

        XCTAssertEqual(saved?.chapterIndex, 7)
    }
}
#endif
