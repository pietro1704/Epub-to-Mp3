#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

/// READING-POSITION-LOST-ON-RETURN (Pietro 2026-12-07): returning to a book sometimes opened its first chapter.
/// The reader wrote its defaults (chapter 0, offset 0) over the saved position when it was left before the saved
/// position had been applied (still loading, reparsing, or restore scheduled); the saved position must always survive.
@MainActor
final class ReaderPositionPersistenceTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "reader-position-persistence-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// The rule converter-core applies: only a reader that restored its saved position may write.
    private let coreRule = ReadingPositionPolicy { request in
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: request) as? [String: Any])
        let resolved = json["restoreResolved"] as? Bool ?? false
        return Data(#"{"write":\#(resolved),"reason":"test"}"#.utf8)
    }

    private func makeReader(policy: ReadingPositionPolicy? = nil) -> (ReaderReadingPosition, ReaderBookDocument) {
        let controller = UIViewController()
        controller.loadViewIfNeeded()
        let selector = #selector(UIViewController.viewDidLoad)
        let composition = ReaderViewComposition(
            view: controller.view, target: controller,
            actions: .init(readerTap: selector, chapterForward: selector, chapterBackward: selector,
                toggleChromeAccessibility: selector, horizontalSwipe: selector, resetFlicker: selector,
                toggleChrome: selector, pageLeft: selector, pageRight: selector,
                previousChapter: selector, nextChapter: selector, retryLoading: selector),
            settings: AppSettings(defaults: defaults), onUpdateFlicker: {}, onPDFPageReady: { _ in }
        )
        composition.scrollView.frame = CGRect(x: 0, y: 0, width: 320, height: 300)
        composition.scrollView.contentSize = CGSize(width: 320, height: 2_000)
        composition.loadingContainer.isHidden = true
        let document = ReaderBookDocument(book: BookEntity(
            id: suite, title: "Position", bookmark: Data([1]),
            displayFilename: "position.epub", addedAt: Date()
        ))
        let position = ReaderReadingPosition(
            document: document, composition: composition, location: ReaderLocation(defaults: defaults),
            progressDefaults: defaults, positionPolicy: policy ?? coreRule,
            facts: { .init(chromeHidden: false, isPaginated: false, isLoading: false, layoutResult: nil) },
            send: { _ in })
        return (position, document)
    }

    private func seedSavedPosition() {
        ReaderProgressStore.save(bookId: suite, chapterIndex: 7, offsetFraction: 0.4, characterOffset: 1_234,
                                 defaults: defaults)
    }

    private func savedEntry() -> ReaderProgressStore.Entry? { ReaderProgressStore.read(bookId: suite, defaults: defaults) }

    func testLeavingWhileTheBookStillLoadsKeepsTheSavedPosition() {
        seedSavedPosition()
        let (position, document) = makeReader()
        document.selectedChapter = 0
        document.hasRestoredInitialPosition = false

        position.persistReadingProgress()

        XCTAssertEqual(savedEntry(), .init(chapterIndex: 7, offsetFraction: 0.4, characterOffset: 1_234),
                       "A reader that has not restored holds defaults, never the place the user stopped")
    }

    func testAScheduledButNotYetAppliedRestoreStillKeepsTheSavedPosition() async {
        seedSavedPosition()
        let (position, document) = makeReader()

        position.restoreReadingProgressIfNeeded()
        XCTAssertTrue(document.hasRestoredInitialPosition)
        position.persistReadingProgress()

        XCTAssertEqual(savedEntry()?.chapterIndex, 7, "Saving before the scheduled restore runs must not write offset 0")
        XCTAssertEqual(savedEntry()?.characterOffset, 1_234)
    }

    func testEveryPositionIsPersistedOnceTheReaderRestored() {
        let (position, document) = makeReader()
        position.restoreReadingProgressIfNeeded()
        XCTAssertNil(savedEntry())

        for chapter in [0, 1, 4, 12] {
            document.selectedChapter = chapter
            position.persistReadingProgress()
            XCTAssertEqual(savedEntry()?.chapterIndex, chapter, "chapter \(chapter) was not persisted")
        }
        // A relaunch reads the same store.
        XCTAssertEqual(ReaderProgressStore.read(bookId: suite, defaults: defaults)?.chapterIndex, 12)
    }

    func testABookWithASavedPositionPersistsNewPositionsAfterTheRestoreRan() async throws {
        seedSavedPosition()
        let (position, document) = makeReader()
        position.restoreReadingProgressIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)
        document.selectedChapter = 8

        position.persistReadingProgress()

        XCTAssertEqual(savedEntry()?.chapterIndex, 8)
    }

    func testANewLoadForgetsTheChapterOfThePreviousBook() {
        let (_, document) = makeReader()
        document.selectedChapter = 9
        document.hasRestoredInitialPosition = true

        document.resetForNewLoad()

        XCTAssertEqual(document.selectedChapter, 0, "A reused reader must not open the new book at the old book's chapter")
        XCTAssertFalse(document.hasRestoredInitialPosition)
    }

    /// With the real converter-ffi.
    func testTheEmbeddedCoreRefusesAnUnrestoredWrite() {
        seedSavedPosition()
        let (position, document) = makeReader(policy: ReadingPositionPolicy())
        document.hasRestoredInitialPosition = false

        position.persistReadingProgress()

        XCTAssertEqual(savedEntry()?.chapterIndex, 7)
    }

    func testWithoutTheCoreLibraryTheWriteGoesAheadAsBefore() {
        let unavailable = ReadingPositionPolicy { _ in throw EmbeddedConverterError.artifactUnavailable }
        XCTAssertTrue(unavailable.shouldWrite(restoreResolved: false, chapterIndex: 0, chapterCount: nil))
    }
}
#endif
