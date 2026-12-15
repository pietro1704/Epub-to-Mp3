import XCTest
@testable import EpubToMp3

@MainActor
final class ReaderSearchScopeTests: XCTestCase {
    func testNativeSearchWalksLaterChaptersThenWrapsToEarlierChapters() async throws {
        let harness = try NativeReaderTestHarness(chapters: [
            NativeReaderTestHarness.chapter("Earlier unique passage.", index: 3),
            NativeReaderTestHarness.chapter("Currently displayed passage.", index: 7),
            NativeReaderTestHarness.chapter("Later unique passage.", index: 12)
        ])
        harness.installTeardown(in: self)
        harness.showChapter(1)
        harness.annotations.performSearch(query: "LATER UNIQUE")
        #if os(iOS)
        await harness.annotations.waitForSearchCompletion()
        #else
        await harness.annotations.searchTask?.value
        #endif
        XCTAssertEqual(harness.document.selectedChapter, 2)
        XCTAssertTrue(harness.displayed.string.contains("Later unique"))
        XCTAssertEqual(UserDefaults.standard.integer(forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey), 11)
        harness.annotations.performSearch(query: "Earlier unique")
        #if os(iOS)
        await harness.annotations.waitForSearchCompletion()
        #else
        await harness.annotations.searchTask?.value
        #endif
        XCTAssertEqual(harness.document.selectedChapter, 0)
        XCTAssertTrue(harness.displayed.string.contains("Earlier unique"))
        XCTAssertEqual(harness.persisted, 2)
        XCTAssertEqual(harness.renderedIndices, [1, 2, 0])
    }

    #if os(macOS)
    /// The parser text of another chapter promises a match that its rendering does not have.
    func testAFalseCandidateReturnsToTheSameScrollPosition() async throws {
        let filler = (1...80).map { "Filler paragraph \($0) follows the winding river through the quiet forest." }
        let html = filler.map { "<p>\($0)</p>" }.joined()
        func chapter(_ index: Int, text: String, html: String) -> EbookFulltext.Chapter {
            .init(index: index, name: "Chapter \(index)", text: text, html: html, css: nil,
                  charCount: nil, segments: nil)
        }
        let harness = try NativeReaderTestHarness(chapters: [
            chapter(1, text: filler.joined(separator: "\n\n"), html: html),
            chapter(2, text: "A phantom word.", html: "<p>Nothing to find.</p>")
        ])
        harness.installTeardown(in: self)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = harness.controller.view
        defer { window.contentView = nil }
        harness.showChapter(0)
        harness.controller.view.layoutSubtreeIfNeeded()
        let clip = harness.composition.contentScrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: 400))
        let before = clip.bounds.origin.y
        XCTAssertGreaterThan(before, 100)

        harness.annotations.performSearch(query: "phantom")
        await harness.annotations.searchTask?.value

        XCTAssertEqual(harness.document.selectedChapter, 0)
        XCTAssertEqual(clip.bounds.origin.y, before, accuracy: 2)
        window.attachedSheet.map(window.endSheet)
    }
    #endif

    func testEmptyCatalogSearchCannotNavigateOrPersistProgress() async throws {
        let harness = try NativeReaderTestHarness(chapters: [])
        harness.installTeardown(in: self)
        harness.annotations.performSearch(query: "missing")
        #if os(iOS)
        await harness.annotations.waitForSearchCompletion()
        #else
        await harness.annotations.searchTask?.value
        #endif
        XCTAssertTrue(harness.renderedIndices.isEmpty)
        XCTAssertEqual(harness.persisted, 0)
    }
}
