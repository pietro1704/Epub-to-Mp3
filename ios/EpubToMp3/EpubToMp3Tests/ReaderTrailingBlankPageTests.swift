import XCTest
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import EpubToMp3

/// A page filled by one tall picture is followed only by blank lines; they must not make a second page (shared
/// pagination used by iOS).
@MainActor
final class ReaderTrailingBlankPageTests: XCTestCase {
    func testBlankLinesAfterAFullPagePictureAddNoPage() {
        let attachment = NSTextAttachment()
        #if canImport(UIKit)
        attachment.image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 652)).image { _ in }
        #else
        attachment.image = NSImage(size: NSSize(width: 300, height: 652))
        #endif
        attachment.bounds = CGRect(x: 0, y: 0, width: 300, height: 652)
        let text = NSMutableAttributedString(attachment: attachment)
        text.append(NSAttributedString(string: "\n\n"))
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 400, height: 10_000))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)

        let result = ReaderPaginatedTextLayout.layout(.init(
            layoutManager: manager, textContainer: container, topInset: 24, bottomInset: 24, pageHeight: 700))

        XCTAssertGreaterThanOrEqual(result.protectedFragments.first?.contentRect.height ?? 0, 652, "the picture is laid out")
        XCTAssertEqual(result.canonicalPageOffsets, [0])
        XCTAssertEqual(result.contentHeight, 700)
    }
}
