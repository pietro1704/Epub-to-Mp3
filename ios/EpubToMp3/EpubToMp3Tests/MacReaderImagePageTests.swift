#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import EpubToMp3

/// An image-only title page (a centered picture followed by an empty page-break block) is one page, centered.
@MainActor
final class MacReaderImagePageTests: XCTestCase {
    func testImageOnlyPageIsOneCenteredPage() throws {
        let suite = "image-page-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rendered = try XCTUnwrap(EpubHtmlRenderer.render(
            html: """
            <html><body><p class="cover"><img src="data:image/png;base64,\(try picture())" alt="title page"/></p>
            <div class="break"></div></body></html>
            """,
            css: """
            p.cover { text-align: center; text-indent: 0; margin: 0 }
            img { width: 828px; height: 1200px }
            div.break { page-break-after: always }
            """,
            textSettings: ReaderTextSettings(settings: AppSettings(defaults: defaults))))
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        let textView = MacReaderTextView(frame: .zero, textContainer: nil)
        textView.isEditable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 32, height: 24)
        scrollView.documentView = textView
        textView.textStorage?.setAttributedString(NSAttributedString(rendered))

        MacReaderTextLayout.fit(textView, in: scrollView, paginated: true)

        let starts = MacReaderTextLayout.pageStarts(of: textView, viewportHeight: scrollView.contentView.bounds.height)
        XCTAssertEqual(starts.count, 1, "no blank second page: \(starts), text \(textView.string.debugDescription)")
        let container = try XCTUnwrap(textView.textContainer)
        let manager = try XCTUnwrap(textView.layoutManager)
        let index = (textView.string as NSString).range(of: "\u{FFFC}").location
        let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: index, length: 1),
                                        actualCharacterRange: nil)
        let drawn = manager.boundingRect(forGlyphRange: glyphs, in: container)
        XCTAssertEqual(drawn.midX, container.containerSize.width / 2, accuracy: 2, "the picture is centered")
    }

    /// The same page through the reader itself, at the window heights where the first proof still showed a blank page.
    func testImageOnlyChapterInTheReaderIsOnePage() throws {
        let html = """
        <html><body><p class="c"><img class="full" src="data:image/png;base64,\(try picture())" alt=""/></p>
        <div class="br"> </div></body></html>
        """
        let harness = try NativeReaderTestHarness(chapters: [
            .init(index: 1, name: "Title page", sourcePath: "text/title.xhtml", text: "", html: html,
                  css: ".c { text-align: center } img.full { width: 828px; height: 1200px } .br { page-break-after: always }",
                  charCount: nil, segments: nil),
        ])
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        let composition = harness.composition
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView?.addSubview(composition.view)
        composition.view.frame = window.contentView?.bounds ?? .zero
        composition.view.autoresizingMask = [.width, .height]

        for height in [CGFloat(560), 640, 700, 760] {
            window.setContentSize(NSSize(width: 820, height: height))
            composition.view.layoutSubtreeIfNeeded()
            harness.showChapter(0)
            composition.view.layoutSubtreeIfNeeded()
            let textView = composition.textView
            let viewport = try XCTUnwrap(textView.enclosingScrollView).contentView.bounds.height
            XCTAssertTrue(textView.string.contains("\u{FFFC}"), "the picture is in the text at \(height)")
            let starts = MacReaderTextLayout.pageStarts(of: textView, viewportHeight: viewport)
            XCTAssertEqual(starts.count, 1, "window \(height), viewport \(viewport): page starts \(starts)")
        }
    }

    private func picture() throws -> String {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 828, pixelsHigh: 1200, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).base64EncodedString()
    }
}
#endif
