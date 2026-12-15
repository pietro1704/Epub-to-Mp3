#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import EpubToMp3

/// A sideways drag, finished unless a phase says otherwise, as UIKit would report it to the reader.
private final class FinishedSwipe: UIPanGestureRecognizer {
    var drag = CGPoint.zero
    var phase = UIGestureRecognizer.State.ended
    override var state: UIGestureRecognizer.State {
        get { phase }
        set {}
    }
    override func translation(in view: UIView?) -> CGPoint { drag }
}

private final class StageCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []
    func append(_ name: String) { lock.lock(); names.append(name); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return names }
    func count(_ name: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return names.filter { $0 == name }.count
    }
}

@MainActor
final class ReaderWholeBookSwipeTests: XCTestCase {
    func testSidewaysSwipeMovesToTheNeighbourChapterStartWithoutReloading() async throws {
        let (controller, stages, close) = try await openReader(layout: .scrolling)
        defer { close() }

        let scroll = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIScrollView }
            .first(where: { $0.accessibilityIdentifier == "reader.viewport" }))
        func mounted(_ chapter: String) -> Bool {
            descendants(scroll).compactMap { $0 as? UITextView }
                .contains { $0.attributedText.string.hasPrefix("\(chapter) chapter line.") }
        }
        for _ in 0..<300 where !(mounted("First") && mounted("Third")) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(mounted("First") && mounted("Third"), "whole-book scroll mounts both neighbours")
        let renders = stages.count("prepared_render_generated")

        // Finger moving left goes to the next chapter, right goes back; a drag down changes nothing.
        for (drag, chapter, epubIndex) in [(CGPoint(x: -160, y: 8), "Third", 2),
                                           (CGPoint(x: 160, y: -8), "Second", 1),
                                           (CGPoint(x: -20, y: 200), "Second", 1)] {
            let before = scroll.contentOffset.y
            let swipe = FinishedSwipe()
            swipe.drag = drag
            controller.perform(NSSelectorFromString("handleHorizontalSwipe:"), with: swipe)
            XCTAssertEqual(controller.currentReaderChapterIndex, epubIndex)
            let expected = abs(drag.x) > abs(drag.y) ? 0 : before
            XCTAssertEqual(scroll.contentOffset.y, expected, accuracy: 0.5)
            XCTAssertTrue(mounted(chapter))
        }
        XCTAssertEqual(stages.count("prepared_render_generated"), renders,
                       "a mounted neighbour takes over in place, without rendering the chapter again")
    }

    /// IOS-PAGE-CURL-LIKE-BOOKS: the sheet follows the finger and only a long enough drag turns it.
    func testThePageCurlFollowsTheFingerAndCommitsOnlyOnRelease() async throws {
        let (controller, _, close) = try await openReader(layout: .paginated)
        defer { close() }
        let scroll = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIScrollView }
            .first(where: { $0.accessibilityIdentifier == "reader.viewport" }))
        func curl() -> UIView? {
            descendants(controller.view).first { $0.accessibilityIdentifier == "reader.pageCurl" }
        }
        func drag(_ x: CGFloat, _ phase: UIGestureRecognizer.State) {
            let swipe = FinishedSwipe()
            swipe.drag = CGPoint(x: x, y: 4)
            swipe.phase = phase
            controller.perform(NSSelectorFromString("handleHorizontalSwipe:"), with: swipe)
        }
        // The next page of the same chapter exists: go to the chapter start first.
        scroll.setContentOffset(.zero, animated: false)

        for (release, turns) in [(CGFloat(-30), false), (-220, true)] {
            drag(-60, .changed)
            XCTAssertNotNil(curl(), "a curl is on screen while the finger is down")
            XCTAssertEqual(scroll.contentOffset.y, 0, accuracy: 0.5, "nothing turns under a held finger")
            drag(release, .ended)
            XCTAssertEqual(scroll.contentOffset.y > 1, turns, "released at \(release)")
            for _ in 0..<200 where curl() != nil { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertNil(curl())
        }
    }

    /// IOS-PAGED-SWIPE-BROKEN: a second pan on the reader view claims the finger before the reader's swipe.
    func testTheReaderSwipeIsTheOnlyPanOnTheReaderView() throws {
        for layout in [ReaderLayout.paginated, .scrolling] {
            let id = "ios-swipe-pan-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
            defer { defaults.removePersistentDomain(forName: id) }
            let settings = AppSettings(defaults: defaults)
            settings.readerLayout = layout
            let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
            let controller = BookOpenScreenController(
                book: BookEntity(id: id, title: "Swipe", bookmark: Data(), displayFilename: "swipe.epub", addedAt: Date()),
                library: LibraryStore(defaults: defaults, defaultsKey: "library"),
                settings: settings,
                bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
                player: player)
            controller.loadViewIfNeeded()

            let pans = (controller.view.gestureRecognizers ?? []).filter { $0 is UIPanGestureRecognizer }
            XCTAssertEqual(pans.count, 1, "\(layout): \(pans)")
        }
    }

    private func openReader(layout: ReaderLayout) async throws
        -> (BookOpenScreenController, StageCounter, () -> Void) {
        let id = "ios-whole-book-swipe-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let book = BookEntity(id: id, title: "Swipe", bookmark: Data([1]),
                              displayFilename: "swipe.epub", addedAt: Date())
        let names = ["First", "Second", "Third"]
        let payload = EbookFulltext(jobId: id, bookTitle: "Swipe", bookAuthor: nil, chapters: names.enumerated().map {
            .init(index: $0.offset + 1, name: $0.element,
                  text: String(repeating: "\($0.element) chapter line.\n", count: 80),
                  html: nil, css: nil, charCount: nil, segments: nil)
        })
        let keys = [ReaderSessionState.currentlyReadingBookIDKey,
                    AudioPlayer.readerCurrentChapterIndexDefaultsKey,
                    AudioPlayer.readerCurrentPageRatioDefaultsKey,
                    AudioPlayer.readerCurrentSentenceIdDefaultsKey]
        let previousDefaults = keys.map { UserDefaults.standard.object(forKey: $0) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let cleanUp = {
            player.stop()
            ReaderProgressStore.evict(bookId: id)
            LocalFulltextCache.evict(bookId: id)
            defaults.removePersistentDomain(forName: id)
            for (key, value) in zip(keys, previousDefaults) { UserDefaults.standard.set(value, forKey: key) }
            try? FileManager.default.removeItem(at: root)
        }
        defaults.set(try JSONEncoder().encode([book]), forKey: "library.\(id)")
        ReaderProgressStore.save(bookId: id, chapterIndex: 1, offsetFraction: 0.5)
        let settings = AppSettings(defaults: defaults)
        settings.readerLayout = layout
        settings.pageTurnStyle = .flip

        let stages = StageCounter()
        let ready = expectation(description: "reader ready")
        let controller = BookOpenScreenController(
            book: book,
            library: LibraryStore(defaults: defaults, defaultsKey: "library.\(id)"),
            settings: settings,
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks.\(id)"),
            player: player,
            preparedRenderer: PreparedChapterRenderer(store: PreparedChapterArchiveStore(directory: root)),
            preparedChapterStore: PreparedReaderChapterStore(directory: root.appendingPathComponent("chapters")),
            preparedFulltextReader: { _ in payload },
            openStageObserver: { name, _ in
                stages.append(name)
                if name == "controls_usable" { ready.fulfill() }
            },
            sessionDefaults: defaults, deferInitialReaderGestures: false
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = controller
        window.makeKeyAndVisible()
        await fulfillment(of: [ready], timeout: 30)
        XCTAssertGreaterThan(stages.count("controls_usable"), 0,
                             "\(stages.all) app state \(UIApplication.shared.applicationState.rawValue)")
        return (controller, stages, {
            window.isHidden = true
            window.rootViewController = nil
            cleanUp()
        })
    }

    private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }
}
#endif
