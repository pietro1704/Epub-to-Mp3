import XCTest

#if os(iOS)
import UIKit

@testable import EpubToMp3

/// IOS-IMAGE-CLIPPED-FIRST-DISPLAY: an image must fit the text width the first time its chapter is shown,
/// not only after the reader leaves the page and comes back.
@MainActor
final class ReaderFirstDisplayImageFitTests: XCTestCase {
    func testWideImageFitsTheTextWidthAfterTheFirstLayout() throws {
        let harness = try makeHarness(chapters: [imageChapter(index: 1), imageChapter(index: 2)])
        harness.showChapter(0)
        settle(harness, passes: 1)
        assertFits(harness, "first display of the opening chapter")
    }

    func testWideImageFitsTheTextWidthInAChapterOpenedAfterAnother() throws {
        let harness = try makeHarness(chapters: [imageChapter(index: 1), imageChapter(index: 2)])
        harness.showChapter(0)
        settle(harness, passes: 2)
        harness.showChapter(1)
        settle(harness, passes: 1)
        assertFits(harness, "first display of the second chapter")
    }

    func testWideImageStillFitsAfterReturningToThePage() throws {
        let harness = try makeHarness(chapters: [imageChapter(index: 1), imageChapter(index: 2)])
        harness.showChapter(0)
        settle(harness, passes: 2)
        harness.showChapter(1)
        settle(harness, passes: 2)
        harness.showChapter(0)
        settle(harness, passes: 2)
        assertFits(harness, "returning to the first chapter")
    }

    private func makeHarness(chapters: [EbookFulltext.Chapter]) throws -> NativeReaderTestHarness {
        let harness = try NativeReaderTestHarness(chapters: chapters)
        harness.installTeardown(in: self)
        harness.settings.pageTurnStyle = .none
        // iPhone 16e logical size.
        harness.controller.view.frame = CGRect(x: 0, y: 0, width: 393, height: 759)
        harness.controller.onLayout = { [weak harness] in harness?.text.layoutCommittedViewport() }
        harness.composition.loadingContainer.isHidden = true
        return harness
    }

    private func settle(_ harness: NativeReaderTestHarness, passes: Int) {
        for _ in 0..<passes {
            harness.composition.view.setNeedsLayout()
            harness.composition.view.layoutIfNeeded()
        }
    }

    private func assertFits(_ harness: NativeReaderTestHarness, _ moment: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        let textView = harness.composition.textView
        let inset = textView.textContainerInset
        let available = textView.bounds.width - inset.left - inset.right
        var sizes: [CGSize] = []
        textView.attributedText.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textView.attributedText.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment { sizes.append(attachment.bounds.size) }
        }
        XCTAssertFalse(sizes.isEmpty, "\(moment): the chapter must carry an image", file: file, line: line)
        for size in sizes {
            XCTAssertGreaterThan(size.width, 0, "\(moment): the image was never sized", file: file, line: line)
            XCTAssertLessThanOrEqual(size.width, available + 0.5,
                                     "\(moment): the image is wider than the \(available) pt text width", file: file, line: line)
        }
    }

    private func imageChapter(index: Int) -> EbookFulltext.Chapter {
        .init(index: index, name: "Chapter \(index)", text: "Before the picture",
              html: "<html><body><p>Before the picture</p><p><img src=\"\(pictureURI())\" alt=\"\"/></p><p>After</p></body></html>",
              css: nil, charCount: nil, segments: nil)
    }

    private func pictureURI() -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1_200, height: 500)
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.darkGray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return "data:image/png;base64,\(data.base64EncodedString())"
    }
}
#endif
