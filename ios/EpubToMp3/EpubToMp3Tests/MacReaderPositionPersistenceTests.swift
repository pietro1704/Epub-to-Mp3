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

    /// SHARED-A2: only the scroll fraction was saved, so a book reopened with another font size landed elsewhere.
    func testReopeningWithAnotherFontSizeShowsTheSamePassage() throws {
        // Short lines grow only in height with a larger font, long paragraphs also wrap more: a fraction drifts.
        let short = (0..<200).map { "Line \($0)." }
        let long = (0..<60).map { number in
            "Paragraph \(number). " + String(repeating: "The river winds through the quiet valley and forest. ", count: 8)
        }
        let text = (short + long).joined(separator: "\n\n")
        let harness = try NativeReaderTestHarness(chapters: [NativeReaderTestHarness.chapter(text, index: 1)])
        harness.installTeardown(in: self)
        let settings = harness.settings
        let size = settings.readerFontSize, layout = settings.readerLayout, columns = settings.readerColumns
        addTeardownBlock { @MainActor in
            settings.readerFontSize = size
            settings.readerLayout = layout
            settings.readerColumns = columns
        }
        settings.readerLayout = .scrolling
        settings.readerColumns = 1
        settings.readerFontSize = 2
        harness.controller.view.layoutSubtreeIfNeeded()
        harness.showChapter(0)
        harness.controller.view.layoutSubtreeIfNeeded()
        harness.document.hasRestoredInitialPosition = true
        let scroll = harness.composition.contentScrollView
        let textView = harness.composition.textView
        func topParagraphCharacter() -> Int {
            MacReaderTextLayout.characterRange(in: scroll.contentView.documentVisibleRect.insetBy(dx: 0, dy: 8),
                                               of: textView)?.location ?? -1
        }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: textView.frame.height / 2))
        scroll.reflectScrolledClipView(scroll.contentView)
        let read = topParagraphCharacter()
        harness.text.persistReadingProgress()

        // A new session with a larger font.
        settings.readerFontSize = 6
        harness.text.heldPassage = nil
        harness.text.applyCurrentReaderTheme()
        harness.showChapter(0)
        harness.controller.view.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: .zero)
        harness.document.hasRestoredInitialPosition = false
        harness.text.restoreReadingProgressIfNeeded(bookId: harness.id) {}

        XCTAssertEqual(Double(topParagraphCharacter()), Double(read), accuracy: 250)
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
