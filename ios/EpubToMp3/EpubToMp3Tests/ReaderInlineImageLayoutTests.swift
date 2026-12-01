import XCTest

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

@testable import EpubToMp3

final class ReaderInlineImageLayoutTests: XCTestCase {
    func testFitsOversizedImageAndSkipsUnchangedLayout() {
        let attachment = NSTextAttachment()
        attachment.image = makeImage(width: 200, height: 100)
        let source = NSMutableAttributedString(string: "Before ")
        source.append(NSAttributedString(attachment: attachment))

        let fitted = ReaderInlineImageLayout.fitting(source, maximumWidth: 80)

        XCTAssertNotNil(fitted)
        XCTAssertEqual(attachment.bounds.size.width, 80, accuracy: 0.001)
        XCTAssertEqual(attachment.bounds.size.height, 40, accuracy: 0.001)
        XCTAssertNil(
            ReaderInlineImageLayout.fitting(
                fitted ?? source,
                maximumWidth: 80
            ),
            "A repeated layout pass must not copy an unchanged chapter."
        )
    }

    /// A portrait image whose width-fitted height exceeds the page is a fragment taller than the usable page: the
    /// paginated layout then falls back to scrolling and edge taps stop turning pages. It is capped to the page.
    func testTallPortraitImageIsCappedToThePageHeightKeepingItsAspect() {
        let attachment = NSTextAttachment()
        attachment.image = makeImage(width: 600, height: 1_600)
        let source = NSMutableAttributedString(string: "Plate ")
        source.append(NSAttributedString(attachment: attachment))

        let fitted = ReaderInlineImageLayout.fitting(source, maximumWidth: 330, maximumHeight: 600)

        XCTAssertNotNil(fitted)
        XCTAssertLessThanOrEqual(attachment.bounds.size.height, 600.001)
        XCTAssertEqual(attachment.bounds.size.height, 600, accuracy: 0.001)
        XCTAssertEqual(attachment.bounds.size.width / attachment.bounds.size.height, 600.0 / 1_600.0, accuracy: 0.001)
        XCTAssertNil(ReaderInlineImageLayout.fitting(fitted ?? source, maximumWidth: 330, maximumHeight: 600),
                     "A repeated pass must not copy an unchanged chapter.")
    }

    func testImagesThatAlreadyFitTheHeightKeepTheWidthOnlyBehaviour() {
        let attachment = NSTextAttachment()
        attachment.image = makeImage(width: 200, height: 100)
        let source = NSMutableAttributedString(string: "Before ")
        source.append(NSAttributedString(attachment: attachment))
        _ = ReaderInlineImageLayout.fitting(source, maximumWidth: 80, maximumHeight: 600)
        XCTAssertEqual(attachment.bounds.size.width, 80, accuracy: 0.001)
        XCTAssertEqual(attachment.bounds.size.height, 40, accuracy: 0.001)
    }

    private func makeImage(width: CGFloat, height: CGFloat) -> PlatformImage {
        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        return renderer.image { _ in }
        #else
        NSImage(size: CGSize(width: width, height: height))
        #endif
    }
}

#if canImport(UIKit)
private typealias PlatformImage = UIImage
#else
private typealias PlatformImage = NSImage
#endif

#if os(iOS)
/// A book that opens on a full-page picture whose publisher CSS gives it vertical margins: the picture
/// must stay one page, and going back to it must leave taps turning pages.
@MainActor
final class ReaderOpeningImagePageTests: XCTestCase {
    func testGoingBackToTheOpeningImageKeepsOnePageAndTapsTurnPages() throws {
        let harness = try NativeReaderTestHarness(chapters: [
            .init(index: 1, name: "Cover", text: "Plate", html: "<html><body><p class=\"plate\"><img src=\"\(pictureURI())\" alt=\"\"/></p></body></html>",
                  css: ".plate { margin: 6em 0; }", charCount: nil, segments: nil),
            NativeReaderTestHarness.chapter(String(repeating: "Synthetic prose line. ", count: 300), index: 2),
        ])
        harness.installTeardown(in: self)
        harness.settings.pageTurnStyle = .none
        // iPhone 16e logical size.
        harness.controller.view.frame = CGRect(x: 0, y: 0, width: 393, height: 759)
        harness.controller.onLayout = { [weak harness] in harness?.text.layoutCommittedViewport() }
        harness.composition.loadingContainer.isHidden = true
        let navigation = ReaderPageNavigation(view: harness.composition.view, scrollView: harness.composition.scrollView,
            pageUnderflowGuard: harness.composition.pageUnderflowGuard, pageOverflowGuard: harness.composition.pageOverflowGuard,
            settings: harness.settings, beforeSnapshot: {})
        let interaction = ReaderInteraction(document: harness.document, composition: harness.composition,
            settings: harness.settings, textPresentation: harness.text, readingPosition: harness.position,
            pageNavigation: navigation, isLoadingContent: { false }, isDeferringReaderGestures: { false },
            toggleChromeVisibility: {}, refreshProbe: {})

        harness.showChapter(1)
        settle(harness)
        interaction.navigatePage(forward: false)
        settle(harness)

        XCTAssertEqual(harness.document.selectedChapter, 0)
        XCTAssertFalse(harness.text.isScrollingFallback, "The opening picture must stay paginated.")
        XCTAssertEqual(harness.composition.textViewport.facts.canonicalPageOffsets.count, 1,
                       "The opening picture is one page.")

        interaction.navigatePage(forward: true)
        settle(harness)
        XCTAssertEqual(harness.document.selectedChapter, 1, "A forward tap must leave the picture.")
    }

    private func settle(_ harness: NativeReaderTestHarness) {
        harness.composition.view.setNeedsLayout()
        harness.composition.view.layoutIfNeeded()
    }

    private func pictureURI() -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 900, height: 2_200)  // taller than a page: the height cap decides its size
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.darkGray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return "data:image/png;base64,\(data.base64EncodedString())"
    }
}
#endif
