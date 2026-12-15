import XCTest
@testable import EpubToMp3

#if os(macOS)
import AppKit

final class MacReaderLinkTests: XCTestCase {
    @MainActor
    func testFootnoteEPUBLinkIsHandledBeforeAppKitCanOpenItExternally() throws {
        let url = try XCTUnwrap(
            EpubHtmlRenderer.readerLinkURL(for: "LordoftheRings_foot-1.xhtml#ref52")
        )
        let textView = MacReaderTextView()
        let contents = NSMutableAttributedString(string: "52")
        contents.addAttribute(.link, value: url, range: NSRange(location: 0, length: contents.length))
        textView.textStorage?.setAttributedString(contents)

        var handledURL: URL?
        var handledText: String?
        textView.onLinkClick = { receivedURL, linkText in
            handledURL = receivedURL
            handledText = linkText
            return true
        }

        let wasHandled = textView.textView(textView, clickedOnLink: url, at: 0)

        XCTAssertTrue(wasHandled)
        XCTAssertEqual(handledURL, url)
        XCTAssertEqual(handledText, "52")
    }

    @MainActor
    func testFootnoteLinkDefersMouseUpToTheTextSystemInsteadOfPaginating() throws {
        let url = try XCTUnwrap(EpubHtmlRenderer.readerLinkURL(for: "notes.xhtml#note-1"))
        let textView = MacReaderTextView()
        let contents = NSMutableAttributedString(string: "1")
        contents.addAttribute(.link, value: url, range: NSRange(location: 0, length: contents.length))
        textView.textStorage?.setAttributedString(contents)

        XCTAssertTrue(textView.shouldDeferMouseUpToTextSystem(at: 0))
        XCTAssertFalse(textView.shouldDeferMouseUpToTextSystem(at: 1))
    }

    @MainActor
    func testLinkCallbackKeepsUnicodeTextAndTheExactRequestedURL() throws {
        let url = try XCTUnwrap(EpubHtmlRenderer.readerLinkURL(for: "notes.xhtml#nota-2"))
        let textView = MacReaderTextView()
        let contents = NSMutableAttributedString(string: "😀 referêncía")
        let range = (contents.string as NSString).range(of: "referêncía")
        contents.addAttribute(.link, value: url, range: range)
        textView.textStorage?.setAttributedString(contents)
        var links: [(URL, String)] = []
        textView.onLinkClick = { received, text in links.append((received, text)); return true }

        XCTAssertTrue(textView.textView(textView, clickedOnLink: url, at: range.location))
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.0, url)
        XCTAssertEqual(links.first?.1, "referêncía")
        XCTAssertFalse(textView.shouldDeferMouseUpToTextSystem(at: contents.length))
    }

    /// PARITY-MAC-LINK-PREVIEW: an internal link must land on its anchor, as the iPhone's "Go to position" does.
    @MainActor
    func testInternalLinkWithAnAnchorLandsOnTheAnchorWhileScrolling() throws {
        try assertAnchorIsVisibleAfterFollowingTheLink(layout: .scrolling)
    }

    @MainActor
    func testInternalLinkWithAnAnchorLandsOnThePageThatHoldsTheAnchor() throws {
        try assertAnchorIsVisibleAfterFollowingTheLink(layout: .paginated)
    }

    /// The anchored element is chosen by its position, even when its text repeats in the chapter.
    @MainActor
    func testAnAnchorWithRepeatedTextLandsOnTheAnchoredOccurrence() throws {
        for layout in [ReaderLayout.scrolling, .paginated] {
            let filler = (1...60).map { "Filler paragraph \($0) follows the winding river through the quiet forest." }
            let paragraphs = ["Ibid."] + filler + ["Ibid."] + filler + ["Ibid."]
            let html = (["<p>Ibid.</p>"] + filler.map { "<p>\($0)</p>" } + ["<p><a id=\"second\"></a>Ibid.</p>"]
                + filler.map { "<p>\($0)</p>" } + ["<p>Ibid.</p>"]).joined()
            let harness = try linkHarness(destination: paragraphs, html: html)
            harness.settings.readerLayout = layout
            harness.controller.view.layoutSubtreeIfNeeded()
            harness.showChapter(0)
            harness.controller.view.layoutSubtreeIfNeeded()
            let url = try XCTUnwrap(EpubHtmlRenderer.readerLinkURL(for: "b.xhtml#second"))
            let window = hostingWindow(harness)
            XCTAssertTrue(harness.annotations.handleReaderLink(url, linkText: "see"))
            try press(L10n.string("reader.link.goToPosition"), in: window)
            harness.controller.view.layoutSubtreeIfNeeded()

            XCTAssertEqual(harness.document.selectedChapter, 1)
            guard harness.document.selectedChapter == 1 else { return }
            let textView = harness.composition.textView
            let text = textView.string as NSString
            let first = text.range(of: "Ibid.")
            let rest = NSRange(location: NSMaxRange(first), length: text.length - NSMaxRange(first))
            let second = text.range(of: "Ibid.", range: rest)
            XCTAssertNotEqual(second.location, NSNotFound)
            let line = try XCTUnwrap(MacReaderTextLayout.lineRect(forCharacterAt: second.location, in: textView))
            let visible = harness.composition.contentScrollView.contentView.bounds
            XCTAssertTrue(visible.minY <= line.minY + 1 && line.maxY <= visible.maxY + 1,
                          "anchor line \(line) is outside the viewport \(visible)")
            window.contentView = nil
        }
    }

    @MainActor
    func testLinkWithoutADestinationShowsTheUnavailableNoticeAndStaysPut() throws {
        for target in ["missing.xhtml", "b.xhtml#nowhere"] {
            let harness = try linkHarness()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = harness.controller.view
            harness.showChapter(0)
            let url = try XCTUnwrap(EpubHtmlRenderer.readerLinkURL(for: target))

            XCTAssertTrue(harness.annotations.handleReaderLink(url, linkText: "see"), target)

            XCTAssertEqual(harness.document.selectedChapter, 0, target)
            let sheet = try XCTUnwrap(window.attachedSheet, target)
            XCTAssertTrue(texts(in: sheet.contentView).contains(L10n.string("reader.link.unavailable")), target)
            window.endSheet(sheet)
        }
    }

    /// PARITY-MAC-LINK-PREVIEW: as on the iPhone, an internal link previews its destination;
    /// only "Go to position" navigates.
    @MainActor
    func testInternalLinkPreviewsTheDestinationAndClosingStaysPut() throws {
        let harness = try linkHarness()
        let window = hostingWindow(harness)
        harness.showChapter(0)
        let url = try XCTUnwrap(EpubHtmlRenderer.readerLinkURL(for: "b.xhtml#target"))

        XCTAssertTrue(harness.annotations.handleReaderLink(url, linkText: "see"))

        XCTAssertEqual(harness.document.selectedChapter, 0, "the preview must not navigate")
        let sheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertTrue(texts(in: sheet.contentView).contains { $0.contains("The marked destination paragraph.") })
        try press(L10n.string("common.close"), in: window)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(harness.document.selectedChapter, 0)
    }

    /// NOTE-SHEET-CROSSREF-KEEPS-JUMP: the jump follows the parser's note list: a same-chapter
    /// cross-reference keeps it, a same-chapter footnote drops it, an endnote elsewhere keeps it.
    @MainActor
    func testJumpFollowsTheParsersNoteListNotJustTheChapter() throws {
        let cases: [(link: String, noteLinks: [String], showOn: Int, jump: Bool)] = [
            ("#target", [], 1, true),
            ("#target", ["#target"], 1, false),
            ("b.xhtml#target", ["b.xhtml#target"], 0, true),
        ]
        for (link, noteLinks, showOn, jump) in cases {
            let harness = try linkHarness(noteLinks: noteLinks)
            let window = hostingWindow(harness)
            harness.showChapter(showOn)
            let url = try XCTUnwrap(EpubHtmlRenderer.readerLinkURL(for: link))
            XCTAssertTrue(harness.annotations.handleReaderLink(url, linkText: "the table"))
            let sheet = try XCTUnwrap(window.attachedSheet, link)
            XCTAssertEqual(buttonTitles(in: sheet.contentView).contains(L10n.string("reader.link.goToPosition")), jump,
                           "\(link) \(noteLinks)")
            window.endSheet(sheet)
        }
    }

    /// Before the whole book is read, the reader holds only the chapter on screen.
    @MainActor
    func testLinksWorkWhileOnlyThePreparedChapterIsLoaded() throws {
        let harness = try linkHarness()
        let window = hostingWindow(harness)
        harness.showChapter(0)
        let chapter = try XCTUnwrap(harness.document.fulltext?.chapters.first)
        harness.document.activePreparedChapter = .init(bookID: "links", title: nil, author: nil,
            chapterOrdinal: 0, chapterCount: 2, chapter: chapter, toc: nil, catalogChapters: nil)
        harness.document.fulltext = nil

        let web = try XCTUnwrap(URL(string: "https://example.com/page"))
        XCTAssertFalse(harness.annotations.handleReaderLink(web, linkText: "site"), "the system opens web links")

        let url = try XCTUnwrap(EpubHtmlRenderer.readerLinkURL(for: "b.xhtml#target"))
        XCTAssertTrue(harness.annotations.handleReaderLink(url, linkText: "see"))
        let sheet = try XCTUnwrap(window.attachedSheet, "a link must not be swallowed silently")
        XCTAssertTrue(texts(in: sheet.contentView).contains(L10n.string("reader.link.unavailable")))
        window.endSheet(sheet)
    }

    @MainActor
    func testNoteAccessoryFitsShortTextAndCapsLongTextAtSixtyPercent() {
        let short = MacReaderNoteAccessory.makeScrollView(text: "One line.", containerHeight: 800)
        let long = MacReaderNoteAccessory.makeScrollView(text: String(repeating: "A long note sentence. ", count: 400),
                                                         containerHeight: 800)
        XCTAssertLessThan(short.frame.height, 800 * 0.2)
        XCTAssertEqual(long.frame.height, 480)
        XCTAssertTrue(long.hasVerticalScroller)
    }

    @MainActor
    private func buttonTitles(in view: NSView?) -> [String] {
        guard let view else { return [] }
        return ((view as? NSButton).map { [$0.title] } ?? []) + view.subviews.flatMap { buttonTitles(in: $0) }
    }

    @MainActor
    private func hostingWindow(_ harness: NativeReaderTestHarness) -> NSWindow {
        let frame = harness.controller.view.frame
        let window = NSWindow(contentRect: frame.isEmpty ? NSRect(x: 0, y: 0, width: 800, height: 600) : frame,
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = harness.controller.view
        addTeardownBlock { @MainActor in window.contentView = nil; window.close() }
        return window
    }

    @MainActor
    private func press(_ title: String, in window: NSWindow) throws {
        func buttons(_ view: NSView) -> [NSButton] { [view].compactMap { $0 as? NSButton } + view.subviews.flatMap(buttons) }
        let content = try XCTUnwrap(window.attachedSheet?.contentView, "no sheet to press \(title) in")
        try XCTUnwrap(buttons(content).first { $0.title == title }).performClick(nil)
        let deadline = Date().addingTimeInterval(2)
        while window.attachedSheet != nil, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }

    @MainActor
    private func assertAnchorIsVisibleAfterFollowingTheLink(layout: ReaderLayout) throws {
        let harness = try linkHarness()
        harness.settings.readerLayout = layout
        harness.controller.view.layoutSubtreeIfNeeded()
        harness.showChapter(0)
        harness.controller.view.layoutSubtreeIfNeeded()
        let url = try XCTUnwrap(EpubHtmlRenderer.readerLinkURL(for: "b.xhtml#target"))

        let window = hostingWindow(harness)
        XCTAssertTrue(harness.annotations.handleReaderLink(url, linkText: "see"))
        try press(L10n.string("reader.link.goToPosition"), in: window)
        harness.controller.view.layoutSubtreeIfNeeded()

        XCTAssertEqual(harness.document.selectedChapter, 1)
        let textView = harness.composition.textView
        let location = (textView.string as NSString).range(of: "The marked destination").location
        XCTAssertNotEqual(location, NSNotFound)
        let line = try XCTUnwrap(MacReaderTextLayout.lineRect(forCharacterAt: location, in: textView))
        let visible = harness.composition.contentScrollView.contentView.bounds
        XCTAssertTrue(visible.minY <= line.minY + 1 && line.maxY <= visible.maxY + 1,
                      "anchor line \(line) is outside the viewport \(visible)")
    }

    @MainActor
    private func linkHarness(destination custom: [String]? = nil, html customHTML: String? = nil,
                             noteLinks: [String] = []) throws -> NativeReaderTestHarness {
        func chapter(_ index: Int, _ path: String, paragraphs: [String], html: String) -> EbookFulltext.Chapter {
            .init(index: index, name: "Chapter \(index)", sourcePath: path, text: paragraphs.joined(separator: "\n\n"),
                  html: html, css: nil, charCount: nil, segments: nil, noteLinks: noteLinks)
        }
        let filler = (1...60).map { "Filler paragraph \($0) follows the winding river through the quiet forest." }
        let destination = filler + ["The marked destination paragraph."] + filler.map { "Later. " + $0 }
        let html = (filler.map { "<p>\($0)</p>" } + ["<p id=\"target\">The marked destination paragraph.</p>"]
            + filler.map { "<p>Later. \($0)</p>" }).joined()
        let harness = try NativeReaderTestHarness(chapters: [
            chapter(1, "text/a.xhtml", paragraphs: ["See the destination."], html: "<p>See the destination.</p>"),
            chapter(2, "text/b.xhtml", paragraphs: custom ?? destination, html: customHTML ?? html),
        ])
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        return harness
    }

    @MainActor
    private func texts(in view: NSView?) -> [String] {
        guard let view else { return [] }
        let own = (view as? NSTextField).map { [$0.stringValue] }
            ?? (view as? NSTextView).map { [$0.string] } ?? []
        return own + view.subviews.flatMap { texts(in: $0) }
    }
}
#endif
