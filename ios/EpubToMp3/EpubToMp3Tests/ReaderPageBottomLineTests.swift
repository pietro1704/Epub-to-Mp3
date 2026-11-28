#if os(iOS)
import UIKit
#else
import AppKit
#endif
import XCTest
@testable import EpubToMp3

/// No reader page may show part of a line at its bottom edge.
@MainActor
final class ReaderPageBottomLineTests: XCTestCase {
    private let lineHeight: CGFloat = 20

    func testALineEndingOnTheReadingLimitLeavesNoCutLineBelowIt() {
        // Top inset 20 plus 25 lines of 20 points ends exactly on the limit of a 552 point page.
        assertNoCutLine(pageHeight: 552)
    }

    func testEveryPageHeightShowsOnlyWholeLines() {
        for pageHeight in stride(from: CGFloat(540), through: 580, by: 1) {
            assertNoCutLine(pageHeight: pageHeight)
        }
    }

    private func assertNoCutLine(pageHeight: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        #if os(iOS)
        let font = UIFont.systemFont(ofSize: 14)
        #else
        let font = NSFont.systemFont(ofSize: 14)
        #endif
        let storage = NSTextStorage(string: String(repeating: "A line of synthetic dialogue.\n", count: 90),
                                    attributes: [.font: font, .paragraphStyle: paragraph])
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 358, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        let layout = ReaderPaginatedTextLayout.layout(.init(layoutManager: manager, textContainer: container,
            topInset: 20, bottomInset: 32, pageHeight: pageHeight))
        let lines = layout.protectedFragments.map(\.contentRect)
        XCTAssertGreaterThan(layout.canonicalPageOffsets.count, 2, file: file, line: line)
        // Canonical pages, and the line tops a restored reading position can land on.
        var cut: [String] = []
        for offset in layout.canonicalPageOffsets + lines.map(\.minY) {
            let end = layout.bottomOverflowMaskRange(at: offset)?.lowerBound ?? offset + pageHeight
            for rect in lines where rect.minY < end - 0.5 && rect.maxY > end + 0.5 {
                cut.append("offset \(offset): line \(rect.minY - offset)-\(rect.maxY - offset) cut at \(end - offset)")
            }
        }
        XCTAssertTrue(cut.isEmpty, "page height \(pageHeight): \(cut.prefix(3))", file: file, line: line)
    }
}
