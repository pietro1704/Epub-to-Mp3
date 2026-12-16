#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

@MainActor
final class IOSMainReaderControllerTests: XCTestCase {
    func testCoverCannotReplaceTheReaderWithAnUnboundOrMissingBook() async throws {
        let suite = "main-reader-cover-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = BookEntity(id: "existing", title: "Existing", bookmark: Data([1]),
                              displayFilename: "existing.epub", addedAt: Date())
        defaults.set(try JSONEncoder().encode([book]), forKey: "library")
        ReaderSessionState.setCurrentlyReading(bookID: "previous-reader", defaults: defaults)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defer { player.stop() }
        let snapshot = try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"embedded-another-book","state":"finished","chapterIndexBase":0,"chapterProgress":[
                {"index":0,"status":"completed","downloadUrl":"file:///tmp/cover.mp3"}]}
            """.utf8))
        player.setSnapshot(snapshot)
        player.services.observation.publishCurrentChapter()
        let presentation = PlayerPresentation(defaults: defaults)
        presentation.showFullPlayer()
        let reader = MainReaderScreenController(library: LibraryStore(defaults: defaults, defaultsKey: "library"),
            settings: AppSettings(defaults: defaults), player: player,
            playerPresentation: presentation,
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            onBrowseLibrary: nil, sessionDefaults: defaults)

        defaults.set("removed-book", forKey: AudioPlayer.currentBookIDDefaultsKey)
        let missingBookOpened = await reader.openAtPlayback(bookID: "removed-book")
        let unboundBookOpened = await reader.openAtPlayback(bookID: book.id)
        defaults.set(book.id, forKey: AudioPlayer.currentBookIDDefaultsKey)
        let wrongOwnerOpened = await reader.openAtPlayback(bookID: book.id)
        XCTAssertFalse(missingBookOpened)
        XCTAssertFalse(unboundBookOpened)
        XCTAssertFalse(wrongOwnerOpened)
        XCTAssertEqual(defaults.string(forKey: ReaderSessionState.currentlyReadingBookIDKey), "previous-reader")
    }

    /// APPLE-GO-TO-READING-REVEALS-PLACE: a playing book whose audio job has no ownership record still
    /// opens (the player then collapses); only a job proven to be another book's keeps the reader where it is.
    func testGoToReadingOpensThePlayingBookWhenTheJobOwnerIsUnknown() async throws {
        let suite = "main-reader-unknown-owner-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = BookEntity(id: "playing", title: "Playing", bookmark: Data([1]),
                              displayFilename: "playing.epub", addedAt: Date())
        defaults.set(try JSONEncoder().encode([book]), forKey: "library")
        ReaderSessionState.setCurrentlyReading(bookID: "previous-reader", defaults: defaults)
        defaults.set(book.id, forKey: AudioPlayer.currentBookIDDefaultsKey)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defer { player.stop() }
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"job-without-record-\(UUID().uuidString)","state":"finished","chapterIndexBase":0,
             "chapterProgress":[{"index":0,"status":"completed","downloadUrl":"file:///tmp/one.mp3"}]}
            """.utf8)))
        player.services.observation.publishCurrentChapter()
        let presentation = PlayerPresentation(defaults: defaults)
        presentation.showFullPlayer()
        let reader = MainReaderScreenController(library: LibraryStore(defaults: defaults, defaultsKey: "library"),
            settings: AppSettings(defaults: defaults), player: player, playerPresentation: presentation,
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            onBrowseLibrary: nil, sessionDefaults: defaults)
        reader.loadViewIfNeeded()

        let opened = await reader.openAtPlayback(bookID: book.id)

        XCTAssertTrue(opened, "A tap is never without effect")
        XCTAssertEqual(defaults.string(forKey: ReaderSessionState.currentlyReadingBookIDKey), book.id)
    }

    /// APPLE-GO-TO-READING-REVEALS-PLACE: a new audio item with nothing confirmed as heard yet names no
    /// passage, so the target is the start of the playing chapter.
    func testGoToReadingTargetIsTheChapterStartWhileThePassageIsUnknown() throws {
        let suite = "main-reader-chapter-start-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("playing", forKey: AudioPlayer.currentBookIDDefaultsKey)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defer { player.stop() }
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"embedded-playing","state":"finished","chapterIndexBase":0,"chapterProgress":[
                {"index":2,"status":"completed","downloadUrl":"file:///tmp/three.mp3"}]}
            """.utf8)))
        player.services.observation.publishCurrentChapter()
        let item = NSObject()
        player.playbackClock.audioOutput.sample(item: ObjectIdentifier(item), seconds: 0, isOutputting: true,
            position: .init(chapterIndex: 2, seconds: 0, duration: 30, sentenceID: nil,
                            itemSeconds: 0, itemDuration: 30))

        guard case .chapterStart(let index) = ReaderGoToReadingTarget(player: player, bookID: "playing") else {
            return XCTFail("The playing chapter is known")
        }
        XCTAssertEqual(index, 2)
    }

    /// APPLE-GO-TO-READING-REVEALS-PLACE: while the book loads the request waits, and lands when loading ends.
    func testGoToReadingWaitsForTheBookToLoadAndThenPositionsTheReader() async throws {
        let id = "main-reader-pending-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let sharedKeys = [ReaderSessionState.currentlyReadingBookIDKey, AudioPlayer.currentBookIDDefaultsKey,
            AudioPlayer.readerCurrentChapterIndexDefaultsKey, AudioPlayer.readerCurrentPageRatioDefaultsKey,
            AudioPlayer.readerCurrentSentenceIdDefaultsKey, "readerProgress.v1", "readerWarmBookIDs.v1"]
        let saved = sharedKeys.map { UserDefaults.standard.object(forKey: $0) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let renderer = PreparedChapterRenderer(store: PreparedChapterArchiveStore(
            directory: root.appendingPathComponent("rendered")))
        addTeardownBlock {
            await renderer.flush()
            try? FileManager.default.removeItem(at: root)
        }
        let book = BookEntity(id: id, title: "Pending", bookmark: Data([1]),
                              displayFilename: "pending.epub", addedAt: Date())
        defaults.set(try JSONEncoder().encode([book]), forKey: "library")
        defaults.set(id, forKey: AudioPlayer.currentBookIDDefaultsKey)
        ReaderSessionState.setCurrentlyReading(bookID: id, defaults: defaults)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: root)
        let settings = AppSettings(defaults: defaults)
        settings.readerLayout = .scrolling
        let bookmarks = BookmarkStore(defaults: defaults, storageKey: "bookmarks")
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"embedded-\(id)","state":"finished","chapterIndexBase":0,"chapterProgress":[
                {"index":0,"status":"completed","downloadUrl":"file:///tmp/one.mp3","textOffset":5000}]}
            """.utf8)))
        player.services.observation.publishCurrentChapter()
        let payload = EbookFulltext(jobId: id, bookTitle: book.title, bookAuthor: nil, chapters: [
            .init(index: 1, name: "Chapter", text: String(repeating: "A complete line of readable fixture text.\n\n",
                  count: 250), html: nil, css: nil, charCount: nil, segments: nil),
        ])
        var sender: AsyncStream<EbookFulltext>.Continuation?
        let gate = AsyncStream<EbookFulltext> { sender = $0 }
        let delivery = try XCTUnwrap(sender)
        let presentation = PlayerPresentation(defaults: defaults)
        presentation.showFullPlayer()
        let main = MainReaderScreenController(library: library, settings: settings, player: player,
            playerPresentation: presentation, bookmarkStore: bookmarks, onBrowseLibrary: nil,
            sessionDefaults: defaults, readerControllerFactory: { book, deferred in
                BookOpenScreenController(book: book, library: library, settings: settings,
                    bookmarkStore: bookmarks, player: player, preparedRenderer: renderer,
                    preparedChapterStore: PreparedReaderChapterStore(
                        directory: root.appendingPathComponent("chapters")),
                    preparedFulltextReader: { _ in await gate.first { _ in true } },
                    preparedFulltextWriter: { _, _, _, _ in },
                    sessionDefaults: defaults, deferInitialReaderGestures: deferred)
            })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 568))
        window.rootViewController = main
        window.makeKeyAndVisible()
        defer {
            delivery.finish()
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
            defaults.removePersistentDomain(forName: id)
            for (key, value) in zip(sharedKeys, saved) { UserDefaults.standard.set(value, forKey: key) }
        }
        XCTAssertTrue(main.isLoadingBookContent)

        let opened = await main.openAtPlayback(bookID: id)

        XCTAssertTrue(opened)
        XCTAssertEqual(main.playbackLocationRequest?.bookID, id, "Loading: the position is still pending")

        delivery.yield(payload)
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        func offset() -> CGFloat {
            descendants(main.view).compactMap { $0 as? UIScrollView }
                .first { $0.accessibilityIdentifier == "reader.viewport" }?.contentOffset.y ?? 0
        }
        for _ in 0..<500 {
            main.view.layoutIfNeeded()
            if !main.isLoadingBookContent, offset() > 0 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(main.playbackLocationRequest?.bookID)
        XCTAssertGreaterThan(offset(), 0, "The reader lands on the narrated text, not on the saved first page")
    }

    func testClosingReaderOverridesARegisteredFallbackBookID() throws {
        let suiteName = "main-reader-close-fallback-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        // The registration domain is shared by the whole process: later tests must not read "stale-book".
        let registration = defaults.volatileDomain(forName: UserDefaults.registrationDomain)
        defer { defaults.setVolatileDomain(registration, forName: UserDefaults.registrationDomain) }
        defaults.register(defaults: [ReaderSessionState.currentlyReadingBookIDKey: "stale-book"])
        defer { defaults.removePersistentDomain(forName: suiteName) }

        ReaderSessionState.setCurrentlyReading(bookID: nil, defaults: defaults)
        ReaderSessionState.setCurrentlyReading(bookID: nil, defaults: defaults)

        XCTAssertEqual(defaults.string(forKey: ReaderSessionState.currentlyReadingBookIDKey), "")
        XCTAssertNil(ReaderLocation(defaults: defaults).readingBookID)
    }

    func testClosingReaderClearsInjectedSessionAndCallsLibraryAction() throws {
        let id = "main-reader-close-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let persistedValue = UserDefaults.standard.object(forKey: ReaderSessionState.currentlyReadingBookIDKey)
        let book = BookEntity(id: id, title: "Close reader", bookmark: Data([1]),
                              displayFilename: "close.epub", addedAt: Date())
        let libraryKey = "library.\(id)"
        defaults.set(try JSONEncoder().encode([book]), forKey: libraryKey)
        let library = LibraryStore(defaults: defaults, defaultsKey: libraryKey)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        ReaderSessionState.setCurrentlyReading(bookID: id, defaults: defaults)
        var didBrowseLibrary = false
        let reader = MainReaderScreenController(
            library: library,
            settings: AppSettings(defaults: defaults),
            player: player,
            playerPresentation: PlayerPresentation(defaults: defaults),
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks.\(id)"),
            onBrowseLibrary: {
                didBrowseLibrary = true
                ReaderSessionState.setCurrentlyReading(bookID: nil, defaults: defaults)
            },
            sessionDefaults: defaults
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 568))
        window.rootViewController = reader
        window.makeKeyAndVisible()
        reader.view.setNeedsLayout()
        reader.view.layoutIfNeeded()

        defer {
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
            defaults.removePersistentDomain(forName: id)
            UserDefaults.standard.set(persistedValue, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        }

        let navigationBar = try XCTUnwrap(reader.view.subviews.compactMap { $0 as? UINavigationBar }.first)
        let closeButton = try XCTUnwrap(navigationBar.items?.first?.leftBarButtonItem)
        _ = closeButton.target?.perform(closeButton.action, with: closeButton)

        XCTAssertTrue(didBrowseLibrary)
        XCTAssertNil(defaults.string(forKey: ReaderSessionState.currentlyReadingBookIDKey))
    }

    func testChromeRoundTripRebindsTheInstalledReaderAndRestoresItsRawViewportOffset() async throws {
        let id = "main-reader-chrome-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let sharedKeys = [ReaderSessionState.currentlyReadingBookIDKey,
            AudioPlayer.currentBookIDDefaultsKey, AudioPlayer.currentChapterIndexDefaultsKey,
            AudioPlayer.readerCurrentChapterIndexDefaultsKey, AudioPlayer.readerCurrentPageRatioDefaultsKey,
            AudioPlayer.readerCurrentSentenceIdDefaultsKey, "readerProgress.v1", "readerWarmBookIDs.v1"]
        let saved = sharedKeys.map { UserDefaults.standard.object(forKey: $0) }
        let widget = UserDefaults(suiteName: WidgetDataSync.appGroupID)
        let widgetKeys = ["currentlyPlayingBookId", "widget.nowPlayingChapterName", "widget.nowPlayingAuthor",
            "widget.nowPlayingProgress", "widget.nowPlayingIsPlaying", "widget.nowPlayingPositionSeconds",
            "widget.nowPlayingDurationSeconds", "widget.nowPlayingChapterRemainingSeconds",
            "widget.nowPlayingBookRemainingSeconds", "widget.nowPlayingTotalChapters"]
        let savedWidget = widgetKeys.map { widget?.object(forKey: $0) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let renderer = PreparedChapterRenderer(store: PreparedChapterArchiveStore(directory: root.appendingPathComponent("rendered")))
        addTeardownBlock {
            await renderer.flush()
            try? FileManager.default.removeItem(at: root)
        }
        let book = BookEntity(id: id, title: "Chrome fixture", bookmark: Data([1]),
            displayFilename: "fixture.epub", addedAt: Date())
        let libraryKey = "library.\(id)"
        defaults.set(try JSONEncoder().encode([book]), forKey: libraryKey)
        ReaderSessionState.setCurrentlyReading(bookID: id, defaults: defaults)
        let library = LibraryStore(defaults: defaults, defaultsKey: libraryKey, importDirectory: root)
        let settings = AppSettings(defaults: defaults)
        settings.readerLayout = .scrolling
        let bookmarks = BookmarkStore(defaults: defaults, storageKey: "bookmarks")
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let payload = EbookFulltext(jobId: id, bookTitle: book.title, bookAuthor: nil, chapters: [
            .init(index: 1, name: "Chapter", text: String(repeating: "A complete line of readable fixture text.\n\n", count: 250),
                html: nil, css: nil, charCount: nil, segments: nil),
        ])
        let chapterStore = PreparedReaderChapterStore(directory: root.appendingPathComponent("chapters"))
        let persisted = expectation(description: "The current generation delegates its exact prepared payload")
        let main = MainReaderScreenController(library: library, settings: settings, player: player,
            playerPresentation: PlayerPresentation(defaults: defaults), bookmarkStore: bookmarks,
            onBrowseLibrary: nil, sessionDefaults: defaults,
            readerControllerFactory: { book, deferred in
                BookOpenScreenController(book: book, library: library, settings: settings,
                    bookmarkStore: bookmarks, player: player, preparedRenderer: renderer,
                    preparedChapterStore: chapterStore,
                    preparedFulltextReader: { requested in requested == id ? payload : nil },
                    preparedFulltextWriter: { written, bookID, ordinal, store in
                        XCTAssertEqual(written, payload)
                        XCTAssertEqual(bookID, id)
                        XCTAssertEqual(ordinal, 0)
                        XCTAssertTrue(store === chapterStore)
                        persisted.fulfill()
                    },
                    sessionDefaults: defaults, deferInitialReaderGestures: deferred)
            })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 568))
        window.rootViewController = main
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
            defaults.removePersistentDomain(forName: id)
            for (key, value) in zip(sharedKeys, saved) { UserDefaults.standard.set(value, forKey: key) }
            for (key, value) in zip(widgetKeys, savedWidget) { widget?.set(value, forKey: key) }
        }
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        let child = try XCTUnwrap(main.children.compactMap { $0 as? BookOpenScreenController }.first)
        let viewport = try XCTUnwrap(descendants(child.view).compactMap { $0 as? UIScrollView }
            .first { $0.accessibilityIdentifier == "reader.viewport" })
        for _ in 0..<200 {
            main.view.layoutIfNeeded()
            if !main.isLoadingBookContent, viewport.contentSize.height > viewport.bounds.height + 600 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        // The app saves the payload in a utility-priority task, which a loaded CI runner can delay for seconds.
        await fulfillment(of: [persisted], timeout: 20)
        XCTAssertFalse(main.isLoadingBookContent)
        XCTAssertGreaterThan(viewport.contentSize.height, viewport.bounds.height + 600)
        let navigation = try XCTUnwrap(main.view.subviews.compactMap { $0 as? UINavigationBar }.first)
        // The scrolling layout overlays the bar (ADR 2026-11-23 reader-paginated-bar-insets): the reader's top stays
        // at the root's top whether the chrome is shown or hidden, so showing it never shifts the text.
        XCTAssertEqual(child.view.frame.minY, 0, accuracy: 0.5)
        viewport.setContentOffset(CGPoint(x: 0, y: 257.375), animated: false)
        // UIKit snaps the offset to the screen's pixel grid (1/3 pt at 3x), so the round trip
        // must restore what the viewport actually stored, not the unsnapped literal.
        let raw = viewport.contentOffset
        for hidden in [true, false, true, false] {
            main.captureReaderViewportTransition()
            XCTAssertTrue(main.applyReaderPresentation(.init(isReaderActive: true, isLoading: false, isChromeHidden: hidden)))
            // Applying presentation swaps constraints without committing transient geometry.
            let topConstraints = main.view.constraints.filter {
                ($0.firstItem as? UIView) === child.view && $0.firstAttribute == .top && $0.isActive
            }
            XCTAssertEqual(topConstraints.count, 1)
            XCTAssertTrue((topConstraints.first?.secondItem as? UIView) === main.view,
                          "Scrolling layout keeps the reader anchored to the root for both chrome states")
            main.view.setNeedsLayout()
            main.view.layoutIfNeeded()
            main.completeReaderChromeLayoutTransition()
            // Completion restores only after the final child viewport has laid out.
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            XCTAssertEqual(child.view.frame.minY, 0, accuracy: 0.5)
            XCTAssertEqual(navigation.isHidden, hidden)
            XCTAssertEqual(viewport.contentOffset.y, raw.y, accuracy: 0.01)
            XCTAssertFalse(main.applyReaderPresentation(.init(isReaderActive: true, isLoading: false, isChromeHidden: hidden)),
                           "Repeating the committed chrome state must be idempotent.")
        }
        await renderer.flush()
    }

    func testOpenStageProfilerEmitsOneRelativeSummaryAtControlsReadiness() {
        let profiler = IOSReaderOpenStageProfiler()
        XCTAssertNil(profiler.record("ignored", at: 1_000_000))
        XCTAssertNil(profiler.record("reader_open_requested", at: 2_000_000))
        XCTAssertNil(profiler.record("reader_load_task_started", at: 8_000_000))
        XCTAssertEqual(
            profiler.record("controls_usable", at: 42_000_000),
            "reader_open_requested=0.0ms,reader_load_task_started=6.0ms,controls_usable=40.0ms"
        )
        XCTAssertNil(profiler.record("after_ready", at: 43_000_000))
    }

    func testRootStartupMarkerPreservesAnEarlierReaderOpenStart() {
        let profiler = IOSReaderOpenStageProfiler()
        XCTAssertNil(profiler.record("reader_open_requested", at: 10_000_000))
        XCTAssertNil(profiler.record("reader_load_task_scheduled", at: 12_000_000))
        profiler.begin("root_view_did_load_started", at: 80_000_000)
        XCTAssertEqual(
            profiler.record("controls_usable", at: 210_000_000),
            "reader_open_requested=0.0ms,reader_load_task_scheduled=2.0ms,root_view_did_load_started=70.0ms,controls_usable=200.0ms"
        )
    }

    func testReentrantRefreshDuringBookControllerCreationDoesNotOpenTheBookTwice() throws {
        let id = "main-reader-reentrant-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let book = BookEntity(id: id, title: "Reentrant reader", bookmark: Data([1]),
                              displayFilename: "reentrant.epub", addedAt: Date())
        let libraryKey = "library.\(id)"
        defaults.set(try JSONEncoder().encode([book]), forKey: libraryKey)
        let library = LibraryStore(defaults: defaults, defaultsKey: libraryKey)
        let settings = AppSettings(defaults: defaults)
        let bookmarkStore = BookmarkStore(defaults: defaults, storageKey: "bookmarks.\(id)")
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let payload = EbookFulltext(jobId: id, bookTitle: book.title, bookAuthor: nil, chapters: [
            .init(index: 1, name: "Chapter", text: "Readable test chapter.", html: nil,
                  css: nil, charCount: 23, segments: nil),
        ])
        let preparedRoot = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let renderer = PreparedChapterRenderer(store: PreparedChapterArchiveStore(directory: preparedRoot))
        addTeardownBlock {
            await renderer.flush()
            try? FileManager.default.removeItem(at: preparedRoot)
        }
        ReaderSessionState.setCurrentlyReading(bookID: id, defaults: defaults)

        let persistedKeys = [ReaderSessionState.currentlyReadingBookIDKey,
                             AudioPlayer.currentBookIDDefaultsKey,
                             AudioPlayer.readerCurrentChapterIndexDefaultsKey,
                             AudioPlayer.readerCurrentPageRatioDefaultsKey,
                             AudioPlayer.readerCurrentSentenceIdDefaultsKey, "readerProgress.v1", "readerWarmBookIDs.v1"]
        let persistedValues = persistedKeys.map { UserDefaults.standard.object(forKey: $0) }
        var mainReader: MainReaderScreenController!
        var constructionCount = 0
        var shouldDeferInitialGesture: Bool?
        var didReenter = false
        mainReader = MainReaderScreenController(
            library: library,
            settings: settings,
            player: player,
            playerPresentation: PlayerPresentation(defaults: defaults),
            bookmarkStore: bookmarkStore,
            onBrowseLibrary: nil,
            sessionDefaults: defaults,
            readerControllerFactory: { book, shouldDefer in
                constructionCount += 1
                shouldDeferInitialGesture = shouldDefer
                if !didReenter {
                    didReenter = true
                    mainReader.update(library: library, settings: settings, onBrowseLibrary: nil)
                }
                return BookOpenScreenController(
                    book: book,
                    library: library,
                    settings: settings,
                    bookmarkStore: bookmarkStore,
                    player: player,
                    preparedRenderer: renderer,
                    preparedChapterStore: PreparedReaderChapterStore(directory: preparedRoot.appendingPathComponent("chapters")),
                    preparedFulltextReader: { _ in payload },
                    preparedFulltextWriter: { _, _, _, _ in },
                    sessionDefaults: defaults,
                    deferInitialReaderGestures: shouldDefer
                )
            }
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 568))
        window.rootViewController = mainReader
        window.makeKeyAndVisible()
        mainReader.view.setNeedsLayout()
        mainReader.view.layoutIfNeeded()

        defer {
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
            mainReader = nil
            defaults.removePersistentDomain(forName: id)
            for (key, value) in zip(persistedKeys, persistedValues) {
                UserDefaults.standard.set(value, forKey: key)
            }
        }

        XCTAssertEqual(constructionCount, 1,
                       "A same-book render reentered during child setup must reuse the pending reader")
        XCTAssertEqual(shouldDeferInitialGesture, false,
                       "A reader restored from the launch session has no opening tap to protect")
    }
}
#endif
