#if os(macOS)
import AppKit
import AVFoundation
import XCTest
@testable import EpubToMp3

extension XCTestCase {
    /// Polls instead of sleeping a fixed time, because the hosted Intel runner
    /// is much slower than a local Mac. The caller still asserts the outcome.
    @MainActor
    @nonobjc func pollUntil(timeout: TimeInterval = 30, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
    }
}

@MainActor
final class MacReaderPagePlaybackChoiceTests: XCTestCase {
    func testPaginatedSnapKeepsShortChapterTailReachable() throws {
        let snap = { (offset: CGFloat) throws -> CGFloat in
            try XCTUnwrap(MacReaderTextPresentation.pageSnapOffset(for: offset, pageHeight: 600, maximumOffset: 1_210))
        }
        // The final page starts at the maximum offset even when the tail is
        // a small fraction of a page.
        XCTAssertEqual(try snap(1_210), 1_210)
        XCTAssertEqual(try snap(1_206), 1_210)
        XCTAssertEqual(try snap(1_204), 1_200)
        XCTAssertEqual(try snap(1_500), 1_210, "Elastic overscroll lands on the final page.")
        XCTAssertEqual(try snap(899), 600)
        XCTAssertEqual(try snap(900), 1_200, "A half-page tie advances, as before.")
        XCTAssertEqual(try snap(-40), 0)
        XCTAssertEqual(MacReaderTextPresentation.pageSnapOffset(for: 0, pageHeight: 600, maximumOffset: 0), 0)
        XCTAssertNil(MacReaderTextPresentation.pageSnapOffset(for: 10, pageHeight: 0, maximumOffset: 100))
    }

    func testFinalVisibleReaderPagePublishesTextStartInsteadOfChapterEnd() async throws {
        let id = "mac-page-anchor-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let standard = UserDefaults.standard
        let keys = [ReaderSessionState.currentlyReadingBookIDKey,
                    AudioPlayer.readerCurrentChapterIndexDefaultsKey,
                    AudioPlayer.readerCurrentPageRatioDefaultsKey, AudioPlayer.readerCurrentSentenceIdDefaultsKey,
                    "readerProgress.v1", "readerWarmBookIDs.v1"]
        let saved = keys.map { standard.object(forKey: $0) }
        let body = String(repeating: "Reader page anchor preserves the beginning of the final visible page. ", count: 100)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: root)
        let source = try EpubFixture.createWithChapter(body: body, includeCover: false)
        let book = try library.importBook(from: source)
        let fulltext = EbookFulltext(jobId: id, bookTitle: book.title, bookAuthor: nil,
            chapters: [.init(index: 1, name: "Chapter", text: body, html: nil, css: nil,
                             charCount: body.count, segments: nil)])
        let settings = AppSettings(defaults: defaults)
        settings.readerLayout = .paginated
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)), location: .standard)
        let restoredPosition = expectation(description: "Saved reader position has committed")
        let reader = MacReaderViewController(library: library, settings: settings, player: player,
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"), onClose: {},
            preparedFulltextReader: { _ in fulltext }, preparedFulltextWriter: { _, _ in },
            initialPositionScheduler: { operation in
                DispatchQueue.main.async {
                    operation()
                    restoredPosition.fulfill()
                }
            })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 700),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil)
            window.contentViewController = nil
            for (key, value) in zip(keys, saved) { standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: id)
            for url in [root, source] { try? FileManager.default.removeItem(at: url) }
        }
        window.contentViewController = reader
        window.makeKeyAndOrderFront(nil)
        reader.setBook(book.id)
        // Text can be laid out before the queued initial-position restore.
        // Scroll notifications intentionally ignore that restoration phase.
        await fulfillment(of: [restoredPosition], timeout: 10)
        var scroll: NSScrollView?
        for _ in 0..<100 {
            reader.view.layoutSubtreeIfNeeded()
            scroll = descendants(in: reader.view).compactMap { $0 as? NSScrollView }.first {
                ($0.documentView as? NSTextView)?.string.contains("Reader page anchor") == true
            }
            if let scroll, (scroll.documentView?.frame.height ?? 0) > scroll.contentView.bounds.height { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let viewport = try XCTUnwrap(scroll)
        let document = try XCTUnwrap(viewport.documentView)
        let end = max(document.frame.height - viewport.contentView.bounds.height, 0)
        XCTAssertGreaterThan(end, 100)
        viewport.contentView.scroll(to: NSPoint(x: 0, y: end))
        viewport.reflectScrolledClipView(viewport.contentView)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: viewport)
        let ratio = try XCTUnwrap(standard.object(forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey) as? Double)
        XCTAssertGreaterThan(ratio, 0)
        XCTAssertLessThan(ratio, 1, "The final reader page starts before the audio chapter's final word.")
        XCTAssertEqual(ReaderProgressStore.read(bookId: book.id)?.offsetFraction ?? 0, 1, accuracy: 0.001,
                       "The audio anchor must not change persisted reader geometry.")
    }

    func testActualPlayerBarOffersPageChoiceAndRetainsContinuation() async throws {
        let id = "mac-reader-page-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let standard = UserDefaults.standard
        let keys = [ReaderSessionState.currentlyReadingBookIDKey,
                    AudioPlayer.currentBookIDDefaultsKey, AudioPlayer.currentChapterIndexDefaultsKey,
                    AudioPlayer.readerCurrentChapterIndexDefaultsKey,
                    AudioPlayer.readerCurrentPageRatioDefaultsKey, AudioPlayer.readerCurrentSentenceIdDefaultsKey,
                    "readerProgress.v1", "readerWarmBookIDs.v1"]
        let saved = keys.map { standard.object(forKey: $0) }
        let widget = UserDefaults(suiteName: WidgetDataSync.appGroupID)
        let widgetKeys = ["currentlyPlayingBookId", "widget.nowPlayingChapterName", "widget.nowPlayingAuthor",
                          "widget.nowPlayingProgress", "widget.nowPlayingIsPlaying", "widget.nowPlayingPositionSeconds",
                          "widget.nowPlayingDurationSeconds", "widget.nowPlayingChapterRemainingSeconds",
                          "widget.nowPlayingBookRemainingSeconds", "widget.nowPlayingTotalChapters"]
        let savedWidget = widgetKeys.map { widget?.object(forKey: $0) }
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: root)
        let source = try EpubFixture.createWithChapter(body: String(repeating: "Reader playback page test. ", count: 50), includeCover: false)
        let book = try library.importBook(from: source)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)), location: .standard)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            player.stop()
            window.orderOut(nil)
            window.contentViewController = nil
            for (key, value) in zip(keys, saved) { standard.set(value, forKey: key) }
            for (key, value) in zip(widgetKeys, savedWidget) { widget?.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: id)
            for url in [root, source] { try? FileManager.default.removeItem(at: url) }
        }
        library.recordConversion(jobId: id, for: book.id)
        standard.set(book.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        standard.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        standard.set(0.0, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        standard.removeObject(forKey: AudioPlayer.readerCurrentSentenceIdDefaultsKey)
        let audio = root.appendingPathComponent("chapter.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480_000))
        buffer.frameLength = buffer.frameCapacity
        try XCTUnwrap(buffer.floatChannelData?[0]).initialize(repeating: 0, count: Int(buffer.frameLength))
        do {
            let file = try AVAudioFile(forWriting: audio, settings: format.settings)
            try file.write(from: buffer)
        }
        let chapter = JobSnapshot.Chapter(index: 0, name: "Page choice", status: "completed",
            downloadUrl: audio.absoluteString, chars: 1300, charsProcessed: 1300,
            progressRatio: 1, durationSeconds: 60, startedAt: nil, completedAt: nil)
        let snapshot = JobSnapshot(jobId: id, state: "finished", bookTitle: "Mac reader choice",
            bookAuthor: nil, coverUrl: nil, coverMimeType: nil, engine: "fixture", voice: nil, language: nil,
            progressPercent: 100, chaptersTotal: 1, chaptersCompleted: 1, chapterProgress: [chapter],
            outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil)
        // State after each transport step, printed with a failed playback wait: the failing runs on CI played
        // from 0 s after "listen from page", with a relative skip still pending, and no step shows where it began.
        var steps: [String] = []
        func note(_ label: String) { steps.append("\(label): \(playbackState(player))") }
        player.play(snapshot: snapshot, restoreAutoplay: false)
        let controller = MacAppKitRootController(settings: AppSettings(defaults: defaults), library: library,
            player: player, bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            playerPresentation: PlayerPresentation(defaults: defaults))
        window.contentViewController = controller
        window.makeKeyAndOrderFront(nil)
        controller.view.layoutSubtreeIfNeeded()
        let item = try XCTUnwrap(player.services.queue.player?.currentItem)
        try await pollUntil { item.status != .unknown }
        XCTAssertEqual(item.status, .readyToPlay)
        // Let startup reader restoration finish before driving transport.
        try await Task.sleep(nanoseconds: 500_000_000)
        note("loaded")
        standard.set(0.0, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        player.resume()
        note("resume")
        player.pause()
        standard.set(0.6, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        note("paused on page 0.6")
        // Transport notifications and the AVPlayer observer update AppKit on
        // subsequent run-loop turns; wait for the actual paused control.
        try await pollUntil {
            buttons(in: controller.view).contains { $0.toolTip == L10n.string("player.play") }
        }
        XCTAssertFalse(player.isPlaying)
        let play = try XCTUnwrap(buttons(in: controller.view).first { $0.toolTip == L10n.string("player.play") })
        play.performClick(nil)
        let sheet = try await waitForSheet(window)
        let page = try XCTUnwrap(buttons(in: try XCTUnwrap(sheet.contentView)).first {
            $0.title == player.resumeChoiceCopy(readerChapterIndex: 0).listenTitle
        })
        page.performClick(nil)
        note("listen chosen")
        try await pollUntil { window.attachedSheet == nil }
        try await waitForPlayback(player, minimum: 35, steps: steps)
        player.pause()
        let pausedAt = player.positionSeconds
        standard.set(0.0, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        play.performClick(nil)
        let continuationSheet = try await waitForSheet(window)
        let continuation = try XCTUnwrap(buttons(in: try XCTUnwrap(continuationSheet.contentView)).first {
            $0.title == player.resumeChoiceCopy(readerChapterIndex: 0).returnTitle
        })
        continuation.performClick(nil)
        note("return chosen")
        try await pollUntil { window.attachedSheet == nil }
        try await waitForPlayback(player, minimum: pausedAt - 1, steps: steps)
        XCTAssertLessThan(player.positionSeconds, pausedAt + 3)
        XCTAssertFalse(buttons(in: controller.view).contains {
            $0.accessibilityIdentifier() == "reader.playCurrentPage"
        })
        standard.set(0.3, forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        play.performClick(nil)
        XCTAssertFalse(player.isPlaying, "A page turn while playing must preserve normal Pause.")
        let cancelledAt = player.positionSeconds
        play.performClick(nil)
        let cancelSheet = try await waitForSheet(window)
        let sheetButtons = buttons(in: try XCTUnwrap(cancelSheet.contentView))
        XCTAssertEqual(Set(sheetButtons.map(\.title)), Set([
            player.resumeChoiceCopy(readerChapterIndex: 0).returnTitle,
            player.resumeChoiceCopy(readerChapterIndex: 0).listenTitle, L10n.string("common.cancel")
        ]))
        let cancel = try XCTUnwrap(sheetButtons.first { $0.title == L10n.string("common.cancel") })
        // A repeated Play (keyboard, menu) while the choice is up must not queue a second one, as on iOS.
        play.performClick(nil)
        cancel.performClick(nil)
        note("cancel chosen")
        try await pollUntil { window.attachedSheet !== cancelSheet }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertNil(window.attachedSheet, "Only one start choice may be asked for.")
        if let queued = window.attachedSheet { window.endSheet(queued, returnCode: .abort) }
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.positionSeconds, cancelledAt, accuracy: 0.5)
        play.performClick(nil)
        let newPageSheet = try await waitForSheet(window)
        try XCTUnwrap(buttons(in: try XCTUnwrap(newPageSheet.contentView)).first {
            $0.title == player.resumeChoiceCopy(readerChapterIndex: 0).listenTitle
        }).performClick(nil)
        try await pollUntil { window.attachedSheet == nil }
        try await waitForPlayback(player, minimum: 17, steps: steps)
        player.pause()
        play.performClick(nil)
        XCTAssertNil(window.attachedSheet, "Unchanged reader page must resume without another choice.")
        // Resuming starts the player asynchronously; wait for it instead of reading it at once.
        try await pollUntil(timeout: 10) { player.isPlaying }
        XCTAssertTrue(player.isPlaying)
    }

    private func buttons(in view: NSView) -> [NSButton] {
        (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
    }

    private func descendants(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants(in: $0) }
    }

    private func waitForSheet(_ window: NSWindow) async throws -> NSWindow {
        try await pollUntil { window.attachedSheet != nil }
        return try XCTUnwrap(window.attachedSheet, "Paused Play after reader movement must offer a choice.")
    }

    private func playbackState(_ player: AudioPlayer) -> String {
        let pending = player.services.seeking.pending
        let item = player.services.queue.player?.currentItem
        let request = pending.chapter.map {
            String(format: "%.3f relative=%d", $0.position, $0.relativeSkip ? 1 : 0)
        } ?? "none"
        return String(format: "item=%.3f itemDur=%.1f clock=%.3f dur=%.1f playing=%d seeking=%d activeSeek=%d proportional=%d ratio=%.3f",
            item?.currentTime().seconds ?? -1, item?.duration.seconds ?? -1, player.positionSeconds,
            player.durationSeconds, player.isPlaying ? 1 : 0, player.isSeeking ? 1 : 0,
            pending.activeID != nil ? 1 : 0, pending.proportional != nil ? 1 : 0,
            player.location.pageRatio ?? -1) + " chapterReq=\(request)"
    }

    /// Waits like `pollUntil` (same 30 s) and records every poll: printed only on failure, so a seek that never
    /// landed, landed late or was replaced shows in the timeline (item time vs published clock, active seek id,
    /// pending chapter/proportional requests, duration).
    private func waitForPlayback(_ player: AudioPlayer, minimum: Double, steps: [String]) async throws {
        var timeline: [String] = []
        let started = Date()
        let deadline = started.addingTimeInterval(30)
        func sample() -> Bool {
            timeline.append(String(format: "t=%.2f ", Date().timeIntervalSince(started)) + playbackState(player))
            return player.isPlaying && !player.isSeeking && player.positionSeconds >= minimum
        }
        while !sample(), Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        let trace = "steps:\n" + steps.joined(separator: "\n") + "\ntimeline (first 12, last 12 of \(timeline.count)):\n"
            + (timeline.prefix(12) + timeline.suffix(12)).joined(separator: "\n")
        XCTAssertTrue(player.isPlaying, trace)
        XCTAssertFalse(player.isSeeking, trace)
        XCTAssertGreaterThanOrEqual(player.positionSeconds, minimum, trace)
    }
}
#endif
