#if os(iOS) && DEBUG
import PDFKit
import UIKit
import XCTest
@testable import EpubToMp3

/// A streamed listening of a long PDF, started far from page 1: the reader marks the sentence that is being
/// spoken on the page that shows it, and a listening started from the visible page is followed without
/// offering "resume following". The chapters of the fixture span ten pages, as in a real book.
@MainActor
final class PDFStreamedNarrationTests: XCTestCase {
    private static let pages = 45
    /// Zero-based index of page 40.
    private static let narratedPage = 39

    @MainActor private struct Rig {
        let bookID: String
        let url: URL
        let document: PDFDocument
        let view: ReaderPDFView
        let pdf: ReaderPDFPresentation
        let map: PDFReadingAudioMap
        let window: UIWindow
        let previousWindow: UIWindow?
        let player: AudioPlayer
        let defaults: UserDefaults
        let suite: String

        func teardown() {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
            player.stop()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }

        func settle() async {
            view.layoutIfNeeded()
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        /// The chapter of the narration map that holds `page`.
        func chapter(of page: Int) throws -> Int { try XCTUnwrap(map.pages[page]?.chapterIndex) }

        /// Source offsets of `Line first…last of page N` in its chapter: one streamed chunk.
        func chunk(page: Int, lines: ClosedRange<Int>) throws -> (offset: Int, length: Int) {
            let text = map.chapters[try chapter(of: page)].text as NSString
            let start = text.range(of: "Line \(lines.lowerBound) of page \(page + 1) ")
            let last = text.range(of: "Line \(lines.upperBound) of page \(page + 1) ")
            XCTAssertNotEqual(start.location, NSNotFound)
            XCTAssertNotEqual(last.location, NSNotFound)
            let end = text.range(of: ".", range: NSRange(location: last.location, length: text.length - last.location))
            return (start.location, NSMaxRange(end) - start.location)
        }

        /// Source offsets of the text from `first` through `last` in `chapter`: one streamed chunk.
        func chunk(chapter: Int, from first: String, through last: String) throws -> (offset: Int, length: Int) {
            let text = map.chapters[chapter].text as NSString
            let start = try XCTUnwrap(Range(text.range(of: first)), "\(first) is not in the chapter")
            let end = try XCTUnwrap(Range(text.range(of: last,
                range: NSRange(location: start.lowerBound, length: text.length - start.lowerBound))), "\(last) is not in the chapter")
            return (start.lowerBound, end.upperBound - start.lowerBound)
        }

        /// Confirmed output of one streamed chunk, `itemSeconds` into its nine seconds. The chapter clock
        /// counts from the start of the listening, not from the start of the chapter.
        func hear(_ item: NSObject, chunk: (offset: Int, length: Int), chapter: Int, itemSeconds: Double) {
            let alignment = SpeechAudioAlignment(tag: Self.tag(sourceOffset: chunk.offset, sourceLength: chunk.length))
            XCTAssertNotNil(alignment?.chunk, "The chunk tag must parse")
            player.playbackClock.audioOutput.sample(item: ObjectIdentifier(item), seconds: itemSeconds, isOutputting: true,
                position: .init(chapterIndex: chapter, seconds: itemSeconds, duration: map.chapterEstimates[chapter] ?? 600,
                    sentenceID: nil, itemSeconds: itemSeconds, itemDuration: 9, alignment: alignment))
        }

        /// A chunk tag as converter-core writes it.
        static func tag(sourceOffset: Int, sourceLength: Int) -> Data {
            let payload = Data("epubtomp3.chunk-anchor\0".utf8)
                + Data(#"{"version":1,"sourceOffset":\#(sourceOffset),"sourceLength":\#(sourceLength)}"#.utf8)
            var frame = Data("PRIV".utf8) + Data([0, 0, UInt8(payload.count >> 8), UInt8(payload.count & 255), 0, 0])
            frame.append(payload)
            let n = frame.count
            return Data([73, 68, 51, 3, 0, 0, UInt8((n >> 21) & 127), UInt8((n >> 14) & 127),
                         UInt8((n >> 7) & 127), UInt8(n & 127)]) + frame
        }

        /// A scrolling reader shows several pages at once, and its current page is the one at mid-height:
        /// the narrated page is shown when it is the current page or one of the visible ones.
        func shows(_ page: Int) -> Bool {
            pdf.currentPage == page || view.visiblePages.contains { document.index(for: $0) == page }
        }

        var highlighted: [PDFSelection] { view.highlightedSelections ?? [] }
        var highlightedText: String { highlighted.compactMap(\.string).joined(separator: " | ") }
        var highlightedPages: Set<Int> {
            Set(highlighted.flatMap(\.pages).map { document.index(for: $0) })
        }

        /// Pixels of the rendered window tinted like the narration mark, inside the marked glyph bounds.
        func markedPixels() -> Int {
            guard let selection = highlighted.first, let page = selection.pages.first else { return 0 }
            let bounds = view.convert(view.convert(selection.bounds(for: page), from: page), to: window)
                .intersection(window.bounds)
            guard !bounds.isEmpty else { return 0 }
            return Self.yellowPixels(of: window, in: bounds)
        }

        static func yellowPixels(of window: UIWindow, in rect: CGRect) -> Int {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard let source = image.cgImage else { return 0 }
            let width = source.width, height = source.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            var count = 0
            for y in max(0, Int(rect.minY))..<min(height, Int(rect.maxY.rounded(.up))) {
                for x in max(0, Int(rect.minX))..<min(width, Int(rect.maxX.rounded(.up))) {
                    let at = (y * width + x) * 4
                    // Yellow over the white page: red and green stay high, blue drops.
                    if Int(pixels[at]) - Int(pixels[at + 2]) > 25, pixels[at + 1] > 150 { count += 1 }
                }
            }
            return count
        }
    }

    /// `source` replaces the long generated book.
    private func makeRig(layout: ReaderLayout = .paginated, source: Data? = nil) throws -> Rig {
        let bookID = "pdf-streamed-\(UUID().uuidString)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(bookID).pdf")
        try (source ?? UITestGeneratedPDF.data(pages: Self.pages)).write(to: url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let metadata = try ConverterFFIAdapter().openBook(at: url).metadataJSON
        let suite = bookID
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let settings = AppSettings(defaults: defaults)
        settings.readerLayout = layout
        settings.readerAudioTrackingEnabled = true
        // The player reads the reader location from its resume store's defaults.
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let host = UIViewController()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        let previousWindow = scene?.windows.first(where: \.isKeyWindow)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        window.rootViewController = host
        let view = ReaderPDFView(frame: window.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.addSubview(view)
        window.makeKeyAndVisible()
        let pdf = ReaderPDFPresentation(view: view, bookID: bookID, defaults: defaults, settings: settings, player: player)
        pdf.load(document: document, metadata: metadata)
        view.layoutIfNeeded()
        let map = try XCTUnwrap(pdf.audioMap, "The synthetic PDF must have a narration map")
        let rig = Rig(bookID: bookID, url: url, document: document, view: view, pdf: pdf, map: map, window: window,
                      previousWindow: previousWindow, player: player, defaults: defaults, suite: suite)
        if source == nil {
            // The journey needs a chapter that starts pages before the narrated one.
            let chapter = try rig.chapter(of: Self.narratedPage)
            XCTAssertEqual(map.pages[Self.narratedPage - 5]?.chapterIndex, chapter, "The chapter must span several pages")
        }
        return rig
    }

    private func eventually(timeout: Int = 80, _ rig: Rig, feeding feed: () throws -> Void = {},
                            _ condition: () throws -> Bool) async rethrows -> Bool {
        for _ in 0..<timeout {
            try feed()
            await rig.settle()
            if try condition() { return true }
        }
        return false
    }

    /// The reader's book is being played from `chapter` (zero-based), as a streamed listening reports it.
    private func narrate(_ rig: Rig, chapter: Int) throws {
        rig.defaults.set(rig.bookID, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        rig.player.location.readerChapter = chapter
        rig.player.services.navigation.rememberReaderPlaybackAnchor()
        rig.player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"\(rig.bookID)","state":"finished","chapterIndexBase":0,"chapterProgress":[
                {"index":\(chapter),"status":"completed","downloadUrl":"file:///tmp/\(rig.bookID).mp3","textOffset":0}]}
            """.utf8)))
        rig.player.services.observation.publishCurrentChapter()
        rig.player.playbackPlayingChanged(true)
        XCTAssertTrue(rig.player.isPlaybackForReaderBook(rig.bookID))
    }

    private func assertMarksTheSpokenSentence(layout: ReaderLayout) async throws {
        let rig = try makeRig(layout: layout)
        defer { rig.teardown() }
        let page = Self.narratedPage
        let chapter = try rig.chapter(of: page)
        let chunk = try rig.chunk(page: page, lines: 12...14)
        for _ in 0..<4 { await rig.settle() }
        XCTAssertEqual(Rig.yellowPixels(of: rig.window, in: rig.window.bounds), 0, "Nothing is marked before the narration")

        try narrate(rig, chapter: chapter)
        let item = NSObject()
        var step = 0
        // Line 12 is the first third of the chunk; the samples keep advancing and stay inside it.
        let feed = {
            step += 1
            rig.hear(item, chunk: chunk, chapter: chapter, itemSeconds: 0.3 + Double(step) * 0.025)
        }
        let spoken = "Line 12 of page \(page + 1) "
        let marked = await eventually(rig, feeding: feed) {
            rig.shows(page) && rig.highlightedText.contains(spoken) && rig.markedPixels() > 40
        }
        XCTAssertTrue(rig.shows(page), "The reader shows the narrated page, not page \(String(describing: rig.pdf.currentPage))")
        XCTAssertEqual(rig.highlightedPages, [page], "The mark belongs on the narrated page, got: \(rig.highlightedText)")
        XCTAssertTrue(rig.highlightedText.contains(spoken), "The spoken sentence must be marked, got: \(rig.highlightedText)")
        XCTAssertFalse(rig.highlightedText.contains("Line 11 of page"), rig.highlightedText)
        XCTAssertFalse(rig.highlightedText.contains("Line 13 of page"), rig.highlightedText)
        XCTAssertGreaterThan(rig.markedPixels(), 40, "The mark must be drawn over the sentence on the visible page")
        XCTAssertTrue(marked)
        XCTAssertFalse(rig.pdf.isFollowPaused, "Nothing to resume while the reader follows the narration")
    }

    func testStreamedChunkMarksTheSpokenSentenceOnTheNarratedPageWhenPaginated() async throws {
        try await assertMarksTheSpokenSentence(layout: .paginated)
    }

    func testStreamedChunkMarksTheSpokenSentenceOnTheNarratedPageWhenScrolling() async throws {
        try await assertMarksTheSpokenSentence(layout: .scrolling)
    }

    /// PDF-SCROLL-MODE-FOLLOW-HIGHLIGHT: a page taller than the window is "visible" while the spoken line is below
    /// it, so the reader never scrolled and the mark was never seen.
    func testScrollingReaderKeepsTheMarkedSentenceInsideTheWindow() async throws {
        let rig = try makeRig(layout: .scrolling)
        defer { rig.teardown() }
        rig.window.frame = CGRect(x: 0, y: 0, width: 390, height: 420)
        rig.window.layoutIfNeeded()
        let page = Self.narratedPage
        let chapter = try rig.chapter(of: page)
        try narrate(rig, chapter: chapter)
        let item = NSObject()
        // Down the page line by line: each sentence must be brought inside the window.
        for line in [2, 14, 26] {
            let chunk = try rig.chunk(page: page, lines: line...line)
            var step = 0
            let spoken = "Line \(line) of page \(page + 1) "
            let inside = await eventually(rig, feeding: {
                step += 1
                rig.hear(item, chunk: chunk, chapter: chapter, itemSeconds: 0.3 + Double(step) * 0.025)
            }) {
                guard rig.highlightedText.contains(spoken), let selection = rig.highlighted.first,
                      let marked = selection.pages.first else { return false }
                return rig.view.bounds.insetBy(dx: 0, dy: -1).contains(
                    CGPoint(x: rig.view.bounds.midX, y: rig.view.convert(selection.bounds(for: marked), from: marked).midY))
            }
            XCTAssertTrue(inside, "\(spoken)must be on screen, marked: \(rig.highlightedText)")
        }
        XCTAssertFalse(rig.pdf.isFollowPaused, "The narration moved, not the user")
    }

    /// A sentence that starts on one page and ends on the next is marked where it is being spoken: the reader
    /// has already turned to that page.
    func testASentenceCrossingPagesIsMarkedOnThePageThatIsBeingSpoken() async throws {
        var texts = (1...14).map { "Quiet passage number \($0) of the harbour log." }
        texts[2] = "Before the storm the keeper counted seven grey boats while"
        texts[3] = "the tide kept rising under the old pier. Afterwards the harbour slept."
        let source = try PdfFixture.createPlainText(pages: texts)
        defer { try? FileManager.default.removeItem(at: source) }
        let rig = try makeRig(source: Data(contentsOf: source))
        defer { rig.teardown() }
        let chapter = try rig.chapter(of: 3)
        XCTAssertEqual(try rig.chapter(of: 2), chapter, "Both halves of the sentence belong to one chapter")
        let chunk = try rig.chunk(chapter: chapter, from: "Before the storm", through: "old pier.")

        try narrate(rig, chapter: chapter)
        let item = NSObject()
        var step = 0
        // The last quarter of the chunk is on the second of the two pages.
        let feed = {
            step += 1
            rig.hear(item, chunk: chunk, chapter: chapter, itemSeconds: 7 + Double(step) * 0.02)
        }
        let marked = await eventually(rig, feeding: feed) {
            rig.pdf.currentPage == 3 && rig.highlightedPages == [3] && rig.markedPixels() > 40
        }
        XCTAssertEqual(rig.pdf.currentPage, 3, "The reader shows the page that is being spoken")
        XCTAssertEqual(rig.highlightedPages, [3], "The mark belongs on the page being spoken, got: \(rig.highlightedText)")
        XCTAssertTrue(rig.highlightedText.contains("the tide kept rising under the old pier"), rig.highlightedText)
        XCTAssertFalse(rig.highlightedText.contains("Afterwards"), rig.highlightedText)
        XCTAssertGreaterThan(rig.markedPixels(), 40, "The mark must be drawn over the sentence on the visible page")
        XCTAssertTrue(marked)
    }

    /// Pages turned by hand before anything is narrated, then Listen on the visible page: the reader follows
    /// that listening. A page turned by hand during the narration still pauses following.
    func testListeningStartedFromAPageReachedByHandIsFollowedWithoutOfferingToResume() async throws {
        let rig = try makeRig()
        defer { rig.teardown() }
        let page = Self.narratedPage
        let chapter = try rig.chapter(of: page)
        rig.view.go(to: try XCTUnwrap(rig.document.page(at: page - 1)))
        for _ in 0..<3 { await rig.settle() }
        rig.pdf.turnPage(forward: true)
        for _ in 0..<5 { await rig.settle() }
        XCTAssertEqual(rig.pdf.currentPage, page)

        rig.defaults.set(rig.bookID, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        rig.player.location.readerChapter = chapter
        let book = BookEntity(id: rig.bookID, title: "Long PDF", bookmark: Data([1]),
                              displayFilename: "long.pdf", addedAt: Date())
        var failures: [Error] = []
        let session = ReaderListeningSession(
            player: rig.player, playerPresentation: PlayerPresentation(defaults: rig.defaults),
            // The conversion stays busy; the test plays the part of its audio.
            conversionExecutor: { _, _, _, _, _, _, _, _, _ in
                try await Task.sleep(nanoseconds: 120_000_000_000)
                throw CancellationError()
            }, currentBookID: { rig.bookID }, openBook: { _ in rig.url },
            recordConversion: { _, _ in XCTFail("No audio is produced by this test") },
            reportFailure: { error in
                if !(error is CancellationError) { failures.append(error) }
            }
        )
        defer { session.cancel() }
        let anchor = try XCTUnwrap(rig.pdf.currentAnchor ?? rig.map.playbackAnchor(page: page))
        XCTAssertEqual(anchor.chapterIndex, chapter)
        session.start(book: book, priority: chapter, pageRatio: nil, catalog: [],
                      conversionOptions: NarrationConversionOptions.current(for: AppSettings(defaults: rig.defaults).ttsPreferences),
                      presentsFullPlayer: false, chapterEstimates: rig.map.chapterEstimates, pdfAnchor: anchor)
        let started = try await eventually(rig) {
            rig.player.snapshot?.jobId == session.listeningJobID && rig.player.isPlaybackForReaderBook(rig.bookID)
        }
        XCTAssertTrue(started, "The listening must take the player over: \(failures)")
        rig.player.playbackPlayingChanged(true)

        // Before any audio is heard the reader stays on the page the listening was started from.
        for _ in 0..<10 { await rig.settle() }
        XCTAssertEqual(rig.pdf.currentPage, page, "Starting to listen must not move the reader")

        let first = NSObject()
        var step = 0
        let hearPage40 = {
            step += 1
            rig.hear(first, chunk: try rig.chunk(page: page, lines: 12...14), chapter: chapter,
                     itemSeconds: min(8, 0.3 + Double(step) * 0.05))
        }
        for _ in 0..<12 {
            try hearPage40()
            await rig.settle()
        }
        XCTAssertEqual(rig.pdf.currentPage, page)
        XCTAssertTrue(rig.player.readerPairing.isPaired, "The reader shows what is being narrated")
        XCTAssertFalse(rig.pdf.isFollowPaused, "A listening started from the visible page is being followed")

        // The narration reaches the next page: the reader turns by itself.
        let second = NSObject()
        step = 0
        let hearPage41 = {
            step += 1
            rig.hear(second, chunk: try rig.chunk(page: page + 1, lines: 2...4), chapter: try rig.chapter(of: page + 1),
                     itemSeconds: min(8, 0.3 + Double(step) * 0.05))
        }
        let followed = try await eventually(rig, feeding: hearPage41) { rig.pdf.currentPage == page + 1 }
        XCTAssertTrue(followed, "The reader must turn to the page the narration reached")
        XCTAssertFalse(rig.pdf.isFollowPaused, "Following by itself is not a manual page turn")

        // The user's interruption still holds.
        rig.pdf.turnPage(forward: false)
        for _ in 0..<12 {
            try hearPage41()
            await rig.settle()
        }
        XCTAssertEqual(rig.pdf.currentPage, page, "A manual page turn must not be undone by following")
        XCTAssertTrue(rig.pdf.isFollowPaused, "A manual page turn pauses following and offers to resume")
        XCTAssertTrue(failures.isEmpty, "\(failures)")
    }

    /// The expanded player and the reader chrome resize the page while narration plays. A resize between two
    /// streamed chunks, when no position is confirmed, is not a page turned by the user.
    func testAResizeBetweenStreamedChunksIsNotAManualPageTurn() async throws {
        let rig = try makeRig()
        defer { rig.teardown() }
        let page = Self.narratedPage
        let chapter = try rig.chapter(of: page)
        try narrate(rig, chapter: chapter)
        let first = NSObject()
        var step = 0
        let hear = {
            step += 1
            rig.hear(first, chunk: try rig.chunk(page: page, lines: 12...14), chapter: chapter,
                     itemSeconds: min(8, 0.3 + Double(step) * 0.05))
        }
        let followed = try await eventually(rig, feeding: hear) { rig.pdf.currentPage == page }
        XCTAssertTrue(followed)
        XCTAssertFalse(rig.pdf.isFollowPaused)

        // The first sample of the next chunk: nothing of it is confirmed as heard yet.
        let second = NSObject()
        rig.hear(second, chunk: try rig.chunk(page: page, lines: 15...17), chapter: chapter, itemSeconds: 0)
        XCTAssertTrue(rig.player.playbackClock.audioOutput.isBetweenItems)
        rig.view.frame = rig.view.frame.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 120, right: 0))
        for _ in 0..<4 { await rig.settle() }
        XCTAssertTrue(rig.player.playbackClock.audioOutput.isBetweenItems)
        XCTAssertEqual(rig.pdf.currentPage, page)
        XCTAssertFalse(rig.pdf.isFollowPaused, "The page did not change: the user did not turn it")
    }
}
#endif
