#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

private final class PageSwipe: UIPanGestureRecognizer {
    var drag = CGPoint.zero
    override var state: UIGestureRecognizer.State {
        get { .ended }
        set {}
    }
    override func translation(in view: UIView?) -> CGPoint { drag }
}

/// IOS-IMAGE-CLIPPED-FIRST-DISPLAY: a book that opens on several image-only sections (cover, plate, title page),
/// turned from its first page. Every picture must be whole the first time it is shown, not only on the way back.
@MainActor
final class ReaderImagePageTurnTests: XCTestCase {
    func testPicturesAreWholeWhenTurningFromTheFirstPageWithTheCurl() async throws {
        try await verify(.flip)
    }

    func testPicturesAreWholeWhenTurningFromTheFirstPageWithTheSlide() async throws {
        try await verify(.slide)
    }

    func testPicturesAreWholeWhenTurningFromTheFirstPageWithoutAnimation() async throws {
        try await verify(.none)
    }

    private func verify(_ style: PageTurnStyle) async throws {
        let sizes = [CGSize(width: 904, height: 1_300), CGSize(width: 525, height: 679), CGSize(width: 480, height: 725),
                     CGSize(width: 1_738, height: 2_600)]
        let (controller, close) = try await openReader(sizes: sizes, style: style)
        defer { close() }
        try await settle(controller)
        try assertWholePicture(controller, "\(style): opening page")
        for page in 1..<sizes.count {
            try await turn(controller, forward: true)
            try assertWholePicture(controller, "\(style): first display of page \(page + 1)")
        }
        for page in (0..<sizes.count - 1).reversed() {
            try await turn(controller, forward: false)
            try assertWholePicture(controller, "\(style): return to page \(page + 1)")
        }
    }

    private func turn(_ controller: BookOpenScreenController, forward: Bool) async throws {
        let before = controller.currentReaderChapterIndex
        let swipe = PageSwipe()
        swipe.drag = CGPoint(x: forward ? -160 : 160, y: 4)
        controller.perform(NSSelectorFromString("handleHorizontalSwipe:"), with: swipe)
        XCTAssertNotEqual(controller.currentReaderChapterIndex, before, "the swipe turned the page")
        try await settle(controller)
    }

    /// Lets the turn's animation end, as a reader would before looking at the page.
    private func settle(_ controller: BookOpenScreenController) async throws {
        try await Task.sleep(nanoseconds: 700_000_000)
        for _ in 0..<200 where descendants(controller.view).contains(where: { $0.accessibilityIdentifier == "reader.pageCurl" }) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    /// Each picture has a different colour along every edge; all four must be on screen.
    private func assertWholePicture(_ controller: BookOpenScreenController, _ moment: String,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        let scroll = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIScrollView }
            .first { $0.accessibilityIdentifier == "reader.viewport" })
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        // What is on screen now: no forced update that could repair the page first.
        let image = UIGraphicsImageRenderer(size: controller.view.bounds.size, format: format).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: false)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = moment
        attachment.lifetime = .keepAlways
        add(attachment)
        let seen = edges(in: try XCTUnwrap(image.cgImage))
        let facts = describe(controller, scroll)
        print("IMAGE-PAGE \(moment): seen \(seen) \(facts)")
        XCTAssertEqual(seen, ["bottom", "left", "right", "top"], "\(moment): \(facts)", file: file, line: line)
    }

    private func describe(_ controller: BookOpenScreenController, _ scroll: UIScrollView) -> String {
        guard let textView = descendants(scroll).compactMap({ $0 as? UITextView }).first else { return "no text view" }
        let text = textView.attributedText ?? NSAttributedString()
        var pictures: [String] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            let glyph = textView.layoutManager.glyphIndexForCharacter(at: range.location)
            let line = textView.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let location = textView.layoutManager.location(forGlyphAt: glyph)
            pictures.append("image \(attachment.image?.size ?? .zero) bounds \(attachment.bounds) line \(line) at \(location) "
                + "multiple \(style?.lineHeightMultiple ?? -1) min \(style?.minimumLineHeight ?? -1) "
                + "max \(style?.maximumLineHeight ?? -1) before \(style?.paragraphSpacingBefore ?? -1) after \(style?.paragraphSpacing ?? -1)")
        }
        return "scroll \(scroll.frame) offset \(scroll.contentOffset) content \(scroll.contentSize) "
            + "scrolls \(scroll.isScrollEnabled) text \(textView.frame) insets \(textView.textContainerInset) "
            + "container \(textView.textContainer.size) string \(text.string.debugDescription) \(pictures)"
    }

    private static let edgeColors: [(name: String, rgb: (Int, Int, Int))] = [
        ("top", (255, 0, 0)), ("bottom", (0, 255, 0)), ("left", (0, 0, 255)), ("right", (255, 0, 255)),
    ]

    private func edges(in image: CGImage) -> [String] {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return [] }
        return Self.edgeColors.filter { edge in
            var count = 0
            for index in stride(from: 0, to: pixels.count, by: 4)
            where abs(Int(pixels[index]) - edge.rgb.0) < 60 && abs(Int(pixels[index + 1]) - edge.rgb.1) < 60
                && abs(Int(pixels[index + 2]) - edge.rgb.2) < 60 { count += 1 }
            return count > 200
        }.map(\.name).sorted()
    }

    private func picture(_ size: CGSize) -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let band = size.width * 0.05
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (color, rect) in [
                (UIColor(red: 0, green: 0, blue: 1, alpha: 1), CGRect(x: 0, y: 0, width: band, height: size.height)),
                (UIColor(red: 1, green: 0, blue: 1, alpha: 1), CGRect(x: size.width - band, y: 0, width: band, height: size.height)),
                (UIColor(red: 1, green: 0, blue: 0, alpha: 1), CGRect(x: 0, y: 0, width: size.width, height: band)),
                (UIColor(red: 0, green: 1, blue: 0, alpha: 1), CGRect(x: 0, y: size.height - band, width: size.width, height: band)),
            ] {
                color.setFill()
                context.fill(rect)
            }
        }
        return "data:image/png;base64,\(data.base64EncodedString())"
    }

    private func openReader(sizes: [CGSize], style: PageTurnStyle) async throws -> (BookOpenScreenController, () -> Void) {
        let id = "ios-image-pages-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let book = BookEntity(id: id, title: "Plates", bookmark: Data([1]), displayFilename: "plates.epub", addedAt: Date())
        let payload = EbookFulltext(jobId: id, bookTitle: "Plates", bookAuthor: nil, chapters: sizes.enumerated().map {
            .init(index: $0.offset + 1, name: "Plate \($0.offset + 1)", text: "",
                  html: "<html><body><div class=\"story\"><p class=\"art\"><a id=\"a\"></a><img class=\"o\" "
                    + "src=\"\(picture($0.element))\" alt=\"\"/></p></div></body></html>",
                  css: "p.art { line-height: 1.2; text-align: center; font-size: 1em }", charCount: nil, segments: nil)
        })
        let keys = [ReaderSessionState.currentlyReadingBookIDKey, AudioPlayer.readerCurrentChapterIndexDefaultsKey,
                    AudioPlayer.readerCurrentPageRatioDefaultsKey, AudioPlayer.readerCurrentSentenceIdDefaultsKey]
        let previous = keys.map { UserDefaults.standard.object(forKey: $0) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defaults.set(try JSONEncoder().encode([book]), forKey: "library.\(id)")
        ReaderProgressStore.save(bookId: id, chapterIndex: 0, offsetFraction: 0)
        let settings = AppSettings(defaults: defaults)
        settings.readerLayout = .paginated
        settings.pageTurnStyle = style
        let ready = expectation(description: "reader ready")
        let controller = BookOpenScreenController(
            book: book, library: LibraryStore(defaults: defaults, defaultsKey: "library.\(id)"), settings: settings,
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks.\(id)"), player: player,
            preparedRenderer: PreparedChapterRenderer(store: PreparedChapterArchiveStore(directory: root)),
            preparedChapterStore: PreparedReaderChapterStore(directory: root.appendingPathComponent("chapters")),
            preparedFulltextReader: { _ in payload },
            openStageObserver: { name, _ in if name == "controls_usable" { ready.fulfill() } },
            sessionDefaults: defaults, deferInitialReaderGestures: false)
        // iPhone 16e logical size.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = controller
        window.makeKeyAndVisible()
        await fulfillment(of: [ready], timeout: 30)
        return (controller, {
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
            ReaderProgressStore.evict(bookId: id)
            LocalFulltextCache.evict(bookId: id)
            defaults.removePersistentDomain(forName: id)
            for (key, value) in zip(keys, previous) { UserDefaults.standard.set(value, forKey: key) }
            try? FileManager.default.removeItem(at: root)
        })
    }

    private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }
}
#endif
