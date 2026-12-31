#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// PARITY-MAC-READER-3: like the iPhone, a paginated page says "x of y" and a switch turns it off.
@MainActor
final class MacReaderPageNumbersTests: XCTestCase {
    private var settingsUnderTest: AppSettings?

    func testPaginatedPageShowsItsNumberAndFollowsPageTurns() async throws {
        try await withReader { textView, indicator in
            let label = try XCTUnwrap(indicator(), "missing page indicator")
            let first = label.stringValue
            let total = try XCTUnwrap((2...500).first { first == L10n.string("reader.pageOf", 1, $0) }, "shown: \(first)")
            XCTAssertEqual(textView.onPageTap?(true), true)
            try await Task.sleep(nanoseconds: 200_000_000)
            XCTAssertEqual(label.stringValue, L10n.string("reader.pageOf", 2, total))
            XCTAssertEqual(textView.onPageTap?(false), true)
            try await Task.sleep(nanoseconds: 200_000_000)
            XCTAssertEqual(label.stringValue, first)
            let scroll = try XCTUnwrap(textView.enclosingScrollView)
            let root = try XCTUnwrap(label.window?.contentView)
            XCTAssertFalse(label.convert(label.bounds, to: root).intersects(scroll.convert(scroll.bounds, to: root)),
                           "the indicator must never cover text")
        }
    }

    /// MAC-READER-PAGINATED-SCROLLBAR: like the iPhone, only the scrolling layout has a scroll bar, also after
    /// switching the layout with the book open.
    func testOnlyTheScrollingLayoutHasAScrollBar() async throws {
        for opening in [ReaderLayout.paginated, .scrolling] {
            try await withReader(layout: opening) { textView, _ in
                let scroll = try XCTUnwrap(textView.enclosingScrollView)
                let settings = try XCTUnwrap(settingsUnderTest)
                let other: ReaderLayout = opening == .paginated ? .scrolling : .paginated
                for layout in [opening, other, opening] {
                    settings.readerLayout = layout
                    try await Task.sleep(nanoseconds: 300_000_000)
                    XCTAssertEqual(scroll.hasVerticalScroller, layout == .scrolling,
                                   "opened \(opening.rawValue), now \(layout.rawValue)")
                }
            }
        }
    }

    /// MAC-READER-PAGE-BOTTOM-CLIP: a one-column page holds whole lines only, the next page starts at the next line,
    /// and the page count and the scroll snap use the same page starts.
    func testOneColumnPagesShowWholeLinesOnceEach() async throws {
        try await withReader(columns: 1) { textView, indicator in
            let scroll = try XCTUnwrap(textView.enclosingScrollView)
            let manager = try XCTUnwrap(textView.layoutManager)
            let container = try XCTUnwrap(textView.textContainer)
            manager.ensureLayout(for: container)
            let originY = textView.textContainerOrigin.y
            var lines: [NSRect] = []
            manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { rect, _, _, _, _ in
                lines.append(rect.offsetBy(dx: 0, dy: originY))
            }
            XCTAssertGreaterThan(lines.count, 40)
            /// What the person can read: the viewport minus the bottom mask.
            @MainActor func readable() -> (top: CGFloat, bottom: CGFloat) {
                let visible = scroll.contentView.documentVisibleRect
                let mask = textView.subviews.first { $0.accessibilityIdentifier() == "reader.pageMask" && !$0.isHidden }
                return (visible.minY, min(visible.maxY, mask?.frame.minY ?? visible.maxY))
            }
            var shown: [Int] = []
            var offsets: [CGFloat] = []
            var labels: [String] = []
            while offsets.count < 200 {
                try await Task.sleep(nanoseconds: 150_000_000)
                let (top, bottom) = readable()
                offsets.append(scroll.contentView.bounds.origin.y)
                labels.append(indicator()?.stringValue ?? "")
                for (index, line) in lines.enumerated() where line.maxY > top + 0.5 && line.minY < bottom - 0.5 {
                    XCTAssertTrue(line.minY >= top - 0.5 && line.maxY <= bottom + 0.5,
                                  "page \(offsets.count): line \(index) is cut")
                    shown.append(index)
                }
                if shown.last == lines.count - 1 { break }
                XCTAssertEqual(textView.onPageTap?(true), true)
            }
            XCTAssertEqual(shown, Array(lines.indices), "every line is shown once, in order")
            XCTAssertEqual(labels, (1...labels.count).map { L10n.string("reader.pageOf", $0, labels.count) })

            XCTAssertEqual(textView.onPageTap?(false), true)
            try await Task.sleep(nanoseconds: 150_000_000)
            XCTAssertEqual(scroll.contentView.bounds.origin.y, offsets[offsets.count - 2], accuracy: 0.5,
                           "turning back returns to the previous page start")
        }
    }

    /// MAC-BOTTOM-LINE-GUARD (#1826 on iOS): when a line ends exactly on the reading limit, the line that starts
    /// there belongs to the next page and is never shown cut below it.
    func testALineEndingOnTheReadingLimitLeavesNoCutLineBelowIt() async throws {
        try await withReader(columns: 1) { textView, _ in
            let scroll = try XCTUnwrap(textView.enclosingScrollView)
            let window = try XCTUnwrap(textView.window)
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = 20
            paragraph.maximumLineHeight = 20
            textView.textStorage?.setAttributedString(NSAttributedString(
                string: String(repeating: "A line of synthetic dialogue.\n", count: 200),
                attributes: [.font: NSFont.systemFont(ofSize: 14), .paragraphStyle: paragraph]))
            var exactFits = 0
            // Twenty-one consecutive heights cover every remainder of the 20 point line.
            for height in 660...680 {
                window.setContentSize(NSSize(width: 1100, height: CGFloat(height)))
                window.layoutIfNeeded()
                try await Task.sleep(nanoseconds: 150_000_000)
                let manager = try XCTUnwrap(textView.layoutManager)
                let container = try XCTUnwrap(textView.textContainer)
                manager.ensureLayout(for: container)
                var lines: [NSRect] = []
                manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { rect, _, _, _, _ in
                    lines.append(rect.offsetBy(dx: 0, dy: textView.textContainerOrigin.y))
                }
                for page in 1...3 {
                    let visible = scroll.contentView.documentVisibleRect
                    let limit = visible.minY + visible.height - textView.textContainerInset.height
                    if lines.contains(where: { abs($0.maxY - limit) <= 0.5 }) { exactFits += 1 }
                    let mask = textView.subviews.first { $0.accessibilityIdentifier() == "reader.pageMask" && !$0.isHidden }
                    let bottom = min(visible.maxY, mask?.frame.minY ?? visible.maxY)
                    let cut = lines.filter { $0.minY < bottom - 0.5 && $0.maxY > bottom + 0.5 }
                    XCTAssertTrue(cut.isEmpty, "height \(height), page \(page): lines \(cut) cut at \(bottom)")
                    XCTAssertEqual(textView.onPageTap?(true), true)
                    try await Task.sleep(nanoseconds: 150_000_000)
                }
                for _ in 1...3 {
                    _ = textView.onPageTap?(false)
                    try await Task.sleep(nanoseconds: 150_000_000)
                }
            }
            XCTAssertGreaterThan(exactFits, 0, "no page ended exactly on the limit: the scenario was not exercised")
        }
    }

    /// MAC-READER-IMAGE-AFTER-HEADING-CLIP: a figure scaled to the page height that follows a heading must be shown
    /// whole on one page, never cut at the bottom of the heading's page.
    func testTallFigureAfterAHeadingIsNeverCut() async throws {
        try await withReader(columns: 1) { textView, _ in
            let scroll = try XCTUnwrap(textView.enclosingScrollView)
            let window = try XCTUnwrap(textView.window)
            let attachment = NSTextAttachment()
            attachment.image = NSImage(size: NSSize(width: 653, height: 2200), flipped: false) { rect in
                NSColor.systemOrange.setFill(); rect.fill()
                return true
            }
            let chapter = NSMutableAttributedString(string: "Synthetic heading\n",
                                                    attributes: [.font: NSFont.boldSystemFont(ofSize: 24)])
            chapter.append(NSAttributedString(attachment: attachment))
            chapter.append(NSAttributedString(
                string: "\n" + String(repeating: "Text after the figure. ", count: 400),
                attributes: [.font: NSFont.systemFont(ofSize: 18)]))
            textView.textStorage?.setAttributedString(chapter)
            // A real resize drives the reader's own fit and page mask.
            window.setContentSize(NSSize(width: 1100, height: 660))
            window.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 300_000_000)
            let manager = try XCTUnwrap(textView.layoutManager)
            let container = try XCTUnwrap(textView.textContainer)
            manager.ensureLayout(for: container)
            let index = (textView.string as NSString).range(of: "\u{FFFC}").location
            let glyph = manager.glyphIndexForCharacter(at: index)
            let origin = textView.textContainerOrigin
            let location = manager.location(forGlyphAt: glyph)
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let figure = NSRect(x: origin.x + line.minX + location.x,
                                y: origin.y + line.minY + location.y - attachment.bounds.height,
                                width: attachment.bounds.width, height: attachment.bounds.height)
            var wholeViews = 0
            for page in 1...3 {
                let visible = scroll.contentView.documentVisibleRect
                let mask = textView.subviews.first { $0.accessibilityIdentifier() == "reader.pageMask" && !$0.isHidden }
                let bottom = min(visible.maxY, mask?.frame.minY ?? visible.maxY)
                if figure.maxY > visible.minY + 0.5, figure.minY < bottom - 0.5 {
                    let whole = figure.minY >= visible.minY - 0.5 && figure.maxY <= bottom + 0.5
                    XCTAssertTrue(whole, "page \(page): figure \(figure) is cut by the readable area \(visible.minY)...\(bottom)")
                    if whole { wholeViews += 1 }
                }
                XCTAssertEqual(textView.onPageTap?(true), true)
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            XCTAssertEqual(wholeViews, 1, "the figure is shown whole exactly once")
        }
    }

    /// MAC-FONT-CHANGE-KEEPS-TEXT-POSITION: like the iPhone, a font change keeps the passage on screen.
    func testFontSizeChangeKeepsThePassageOnScreen() async throws {
        for layout in [ReaderLayout.paginated, .scrolling] {
            try await withReader(layout: layout, columns: 1) { textView, _ in
                let settings = try XCTUnwrap(self.settingsUnderTest)
                let scroll = try XCTUnwrap(textView.enclosingScrollView)
                for _ in 1...6 {
                    XCTAssertEqual(textView.onPageTap?(true), true)
                    try await Task.sleep(nanoseconds: 150_000_000)
                }
                @MainActor func visibleCharacters() throws -> NSRange {
                    var area = scroll.contentView.documentVisibleRect
                    area.origin.y += 1
                    area.size.height -= 1
                    return try XCTUnwrap(MacReaderTextLayout.characterRange(in: area, of: textView))
                }
                let passage = try visibleCharacters().location
                let origin = scroll.contentView.bounds.origin.y
                let size = settings.readerFontSize
                for step in [2, 2, -2] {
                    settings.readerFontSize += step
                    try await Task.sleep(nanoseconds: 400_000_000)
                    let shown = try visibleCharacters()
                    XCTAssertTrue(NSLocationInRange(passage, shown),
                                  "\(layout), step \(step): character \(passage) left the screen, shown \(shown)")
                }
                settings.readerFontSize = size
                try await Task.sleep(nanoseconds: 400_000_000)
                XCTAssertEqual(scroll.contentView.bounds.origin.y, origin, accuracy: 1,
                               "\(layout): the original size must return to the original position")
            }
        }
    }

    func testIndicatorFollowsTheSwitchAndTheLayout() async throws {
        try await withReader(showsNumbers: false) { _, indicator in
            XCTAssertNil(indicator(), "switched off")
        }
        try await withReader(layout: .scrolling) { _, indicator in
            XCTAssertNil(indicator(), "scrolling has no pages")
        }
    }

    func testAppearancePanelOffersThePageNumbersSwitch() throws {
        let harness = try NativeReaderTestHarness(chapters: [NativeReaderTestHarness.chapter("Synthetic text.")])
        harness.installTeardown(in: self)
        let settings = harness.settings
        settings.readerLayout = .paginated
        let before = settings.readerShowPageNumbers
        let popover = NSPopover()
        let presentation = MacReaderSettingsPresentation(settings: settings, popover: popover)
        presentation.prepareForTesting()
        func find(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.accessibilityIdentifier() == "readerSettings.showPageNumbers" { return button }
            let children = (view as? NSScrollView)?.documentView.map { [$0] } ?? view.subviews
            return children.lazy.compactMap(find).first
        }
        let root = try XCTUnwrap(popover.contentViewController?.view)
        let toggle = try XCTUnwrap(find(root), "missing page numbers switch")
        XCTAssertEqual(toggle.state, before ? .on : .off)
        toggle.performClick(nil)
        XCTAssertEqual(settings.readerShowPageNumbers, !before)
    }

    /// PAGE-TURN-NATIVE-CURL: the Mac offers the iPhone's three styles and Flip curls the sheet.
    func testAppearancePanelOffersEveryPageTurnStyleOnlyForPaginatedPages() throws {
        let harness = try NativeReaderTestHarness(chapters: [NativeReaderTestHarness.chapter("Synthetic text.")])
        harness.installTeardown(in: self)
        let settings = harness.settings
        settings.readerLayout = .paginated
        settings.pageTurnStyle = .flip
        let popover = NSPopover()
        let presentation = MacReaderSettingsPresentation(settings: settings, popover: popover)
        func picker() throws -> NSPopUpButton? {
            presentation.prepareForTesting()
            let root = try XCTUnwrap(popover.contentViewController?.view)
            return descendant(of: root, identifier: "readerSettings.pageTurnStyle") as? NSPopUpButton
        }
        let popup = try XCTUnwrap(try picker(), "missing page turn style picker")
        XCTAssertEqual(popup.itemTitles, PageTurnStyle.allCases.map(\.displayName))
        XCTAssertEqual(popup.titleOfSelectedItem, PageTurnStyle.flip.displayName)
        XCTAssertEqual(settings.pageTurnStyle, .flip, "opening the panel must not rewrite the stored value")
        popup.selectItem(at: 2)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(settings.pageTurnStyle, PageTurnStyle.none)
        settings.readerLayout = .scrolling
        XCTAssertTrue(try picker()?.isHidden ?? true, "scrolling has no page turns")
    }

    func testPageTurnSlidesOnlyWhenTheStyleAsksForIt() async throws {
        // Reduce Motion is injected: the result must not depend on the machine that runs the test.
        for (style, reduced, slides) in [(PageTurnStyle.slide, false, true), (.flip, false, false),
                                         (.none, false, false), (.slide, true, false)] {
            try await withReader(turnStyle: style, reducesMotion: reduced) { textView, indicator in
                let root = try XCTUnwrap(textView.window?.contentView)
                @MainActor func outgoing() -> NSView? { self.descendant(of: root, identifier: "reader.pageSlide.outgoing") }
                let first = try XCTUnwrap(indicator()).stringValue
                XCTAssertEqual(textView.onPageTap?(true), true)
                XCTAssertEqual(outgoing() != nil, slides, "style \(style.rawValue), reduced \(reduced)")
                // Flip and no-animation turns have no slide overlay: wait for the page to advance too.
                try await self.waitUntil { outgoing() == nil && indicator()?.stringValue != first }
                XCTAssertNil(outgoing(), "the transition must not stay over the text")
                XCTAssertNotEqual(try XCTUnwrap(indicator()).stringValue, first, "the page must advance")
            }
        }
    }

    /// Page-turn overlays leave on an animation completion, which a busy hosted runner can delay
    /// well past the animation length; poll instead of sleeping a fixed time.
    @MainActor
    private func waitUntilGone(_ what: String, timeout: TimeInterval = 5,
                               _ find: () -> NSView?) async throws {
        try await waitUntil(timeout: timeout) { find() == nil }
        XCTAssertNil(find(), what)
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
    }

    /// SLOW-PAGE-TURN: the quickest of up to ten turns, stopping at the first quick one, because a busy
    /// runner only ever makes a turn look slower (three in a row took 0.49 s on a hosted Intel runner).
    func testPageTurnsAreQuick() async throws {
        for (style, overlay) in [(PageTurnStyle.flip, "reader.pageCurl"), (.slide, "reader.pageSlide.outgoing")] {
            try await withReader(turnStyle: style, reducesMotion: false) { textView, _ in
                let root = try XCTUnwrap(textView.window?.contentView)
                var best = TimeInterval.infinity
                // Forward, then back: the fixture need not have ten pages.
                for turn in 0..<10 where best >= 0.32 {
                    XCTAssertEqual(textView.onPageTap?(turn.isMultiple(of: 2)), true)
                    let start = CACurrentMediaTime()
                    XCTAssertNotNil(self.descendant(of: root, identifier: overlay))
                    while self.descendant(of: root, identifier: overlay) != nil, CACurrentMediaTime() - start < 5 {
                        try await Task.sleep(nanoseconds: 5_000_000)
                    }
                    best = min(best, CACurrentMediaTime() - start)
                }
                XCTAssertLessThan(best, 0.32, "\(style.rawValue) must be quick")
            }
        }
    }

    func testFlipTurnsThePageWithACurl() async throws {
        try await withReader(turnStyle: .flip, reducesMotion: false) { textView, _ in
            let root = try XCTUnwrap(textView.window?.contentView)
            XCTAssertEqual(textView.onPageTap?(true), true)
            XCTAssertNotNil(self.descendant(of: root, identifier: "reader.pageCurl"))
            try await self.waitUntilGone("the curl must finish") { self.descendant(of: root, identifier: "reader.pageCurl") }
        }
    }

    func testASidewaysSwipeDragsThePageAndReleasesItEitherWay() async throws {
        try await withReader(turnStyle: .flip, reducesMotion: false) { textView, indicator in
            let root = try XCTUnwrap(textView.window?.contentView)
            let scroll = try XCTUnwrap(textView.enclosingScrollView as? MacReaderScrollView)
            let swipe = try XCTUnwrap(scroll.onSwipe)
            let width = scroll.bounds.width
            @MainActor func curl() -> PageCurlView? {
                self.descendant(of: root, identifier: "reader.pageCurl") as? PageCurlView
            }
            let first = try XCTUnwrap(indicator()).stringValue

            XCTAssertFalse(swipe(0, -20, .began, []), "vertical gestures keep scrolling")
            XCTAssertTrue(swipe(-width * 0.2, 0, .began, []))
            XCTAssertEqual(try XCTUnwrap(curl()).progress, 0.2, accuracy: 0.02, "the sheet follows the fingers")
            XCTAssertEqual(try XCTUnwrap(indicator()).stringValue, first, "nothing turns while dragging")
            XCTAssertTrue(swipe(0, 0, .ended, []))
            try await self.waitUntilGone("a short drag must settle") { curl() }
            XCTAssertEqual(try XCTUnwrap(indicator()).stringValue, first, "a short drag falls back")

            XCTAssertTrue(swipe(-width * 0.5, 0, .began, []))
            XCTAssertTrue(swipe(0, 0, .ended, []))
            XCTAssertTrue(swipe(-30, 0, [], .began), "momentum does not scroll the new page")
            try await self.waitUntilGone("a long drag must finish the turn") { curl() }
            XCTAssertNotEqual(try XCTUnwrap(indicator()).stringValue, first)
        }
    }

    func testASidewaysSwipeInWholeBookScrollMovesToTheNeighbouringChapterStart() async throws {
        try await withReader(layout: .scrolling, columns: 1, extraChapters: ["Second"]) { textView, _ in
            let scroll = try XCTUnwrap(textView.enclosingScrollView as? MacReaderScrollView)
            let swipe = try XCTUnwrap(scroll.onSwipe)
            @MainActor func moveDown() {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: 900))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            moveDown()

            XCTAssertFalse(swipe(0, -20, .began, []), "vertical gestures keep scrolling")
            XCTAssertTrue(swipe(-200, 0, .began, []))
            XCTAssertTrue(swipe(0, 0, .ended, []))
            XCTAssertTrue(textView.string.hasPrefix("Second."))
            XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)

            moveDown()
            XCTAssertTrue(swipe(200, 0, .began, []))
            XCTAssertTrue(swipe(0, 0, .ended, []))
            XCTAssertTrue(textView.string.hasPrefix("A synthetic sentence"))
            XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1)
        }
    }

    /// The sheet must fold along the vertical spine from the right edge, in both directions.
    func testCurlPeelsFromTheRightEdgeAndFollowsProgress() throws {
        func solid(_ red: CGFloat, _ blue: CGFloat) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(red: red, green: 0, blue: blue, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
            return try XCTUnwrap(context.makeImage())
        }
        let red = try solid(1, 0), blue = try solid(0, 1)
        func isRed(_ image: CGImage, _ x: Int, _ y: Int) throws -> Bool {
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y))
            return color.redComponent > 0.6 && color.blueComponent < 0.4
        }
        let forward = PageCurlFrames(outgoing: red, incoming: blue, forward: true)
        let early = try XCTUnwrap(forward.image(at: 0.3))
        for y in [20, 150, 280] {
            XCTAssertTrue(try isRed(early, 10, y), "the spine side still shows the outgoing page")
            XCTAssertFalse(try isRed(early, 395, y), "the right edge already shows the next page")
        }
        XCTAssertFalse(try isRed(try XCTUnwrap(forward.image(at: 1)), 200, 150))
        let backward = PageCurlFrames(outgoing: red, incoming: blue, forward: false)
        let late = try XCTUnwrap(backward.image(at: 0.7))
        XCTAssertFalse(try isRed(late, 10, 150), "the previous page returns from the spine")
        XCTAssertTrue(try isRed(late, 395, 150))
    }

    /// The back of the turning sheet is the page itself in the reader's theme, never white paper.
    func testCurlBackOfADarkPageStaysDark() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let dark = try XCTUnwrap(context.makeImage())
        for forward in [true, false] {
            let middle = try XCTUnwrap(PageCurlFrames(outgoing: dark, incoming: dark, forward: forward).image(at: 0.5))
            let pixels = NSBitmapImageRep(cgImage: middle)
            let brightest = try stride(from: 0, to: 400, by: 2).map {
                try XCTUnwrap(pixels.colorAt(x: $0, y: 150)).redComponent
            }.max()
            XCTAssertLessThan(try XCTUnwrap(brightest), 0.4)
        }
    }

    private func descendant(of view: NSView, identifier: String) -> NSView? {
        if view.accessibilityIdentifier() == identifier { return view }
        let children = (view as? NSScrollView)?.documentView.map { [$0] } ?? view.subviews
        return children.lazy.compactMap { self.descendant(of: $0, identifier: identifier) }.first
    }

    private func withReader(
        showsNumbers: Bool = true, layout: ReaderLayout = .paginated, turnStyle: PageTurnStyle = .none,
        reducesMotion: Bool = false, columns: Int? = nil, extraChapters: [String] = [],
        inspect: @MainActor (MacReaderTextView, () -> NSTextField?) async throws -> Void
    ) async throws {
        let identifier = "reader-pages-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: identifier))
        let standard = UserDefaults.standard
        let keys = [ReaderSessionState.currentlyReadingBookIDKey,
                    AudioPlayer.readerCurrentChapterIndexDefaultsKey,
                    AudioPlayer.readerCurrentPageRatioDefaultsKey,
                    AudioPlayer.readerCurrentSentenceIdDefaultsKey, "readerProgress.v1", "readerWarmBookIDs.v1",
                    "reader.recentTool.v1"]
        let saved = keys.map { standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) { standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: identifier)
        }
        let book = BookEntity(id: identifier, title: "Synthetic pages", bookmark: Data([1]),
                              displayFilename: "pages.epub", addedAt: Date())
        defaults.set(try JSONEncoder().encode([book]), forKey: "library")
        let text = String(repeating: "A synthetic sentence that fills the reading column with words. ", count: 600)
        let chapters = [("Pages", text)] + extraChapters.map { ($0, "\($0). " + text) }
        let payload = EbookFulltext(jobId: identifier, bookTitle: nil, bookAuthor: nil,
                                    chapters: chapters.enumerated().map { position, chapter in
            .init(index: position + 1, name: chapter.0, text: chapter.1, html: nil, css: nil,
                  charCount: chapter.1.count, segments: nil)
        })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(identifier)
        let renderer = PreparedChapterRenderer(store: PreparedChapterArchiveStore(directory: directory))
        let chapterStore = PreparedReaderChapterStore(directory: directory.appendingPathComponent("chapters"))
        defer { try? FileManager.default.removeItem(at: directory) }
        standard.set(identifier, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        let settings = AppSettings(defaults: defaults)
        settingsUnderTest = settings
        settings.readerLayout = layout
        settings.readerShowPageNumbers = showsNumbers
        if let columns { settings.readerColumns = columns }
        settings.pageTurnStyle = turnStyle
        let ready = expectation(description: "reader ready")
        let controller = MacReaderViewController(
            library: LibraryStore(defaults: defaults, defaultsKey: "library"), settings: settings,
            player: AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)), location: .standard),
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"), onClose: {},
            preparedRenderer: renderer, preparedChapterStore: chapterStore,
            preparedFulltextReader: { _ in payload }, preparedFulltextWriter: { _, _ in },
            openStageObserver: { name, _ in if name == "controls_usable" { ready.fulfill() } },
            reducesMotion: { reducesMotion })
        let size = NSSize(width: 1200, height: 700)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(size)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil); window.contentViewController = nil; window.close() }
        window.layoutIfNeeded()
        await fulfillment(of: [ready], timeout: 5)
        window.layoutIfNeeded()
        func findText(in view: NSView) -> MacReaderTextView? {
            if let text = view as? MacReaderTextView { return text }
            return view.subviews.lazy.compactMap { findText(in: $0) }.first
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        func find<T: NSView>(in view: NSView, where matches: (T) -> Bool) -> T? {
            if let found = view as? T, matches(found) { return found }
            for child in view.subviews { if let found = find(in: child, where: matches) { return found } }
            return nil
        }
        let textView: MacReaderTextView = try XCTUnwrap(find(in: controller.view) { _ in true })
        try await inspect(textView) {
            find(in: controller.view) { (field: NSTextField) in
                field.accessibilityIdentifier() == "reader.pageIndicator" && !field.isHiddenOrHasHiddenAncestor
            }
        }
    }
}
#endif
