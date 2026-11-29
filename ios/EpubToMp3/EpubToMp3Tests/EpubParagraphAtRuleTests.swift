import XCTest
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
@testable import EpubToMp3

/// APPLE-PARITY-OF-FLUTTER-FIXES: publisher paragraph rules must survive the statements around them.
@MainActor
final class EpubParagraphAtRuleTests: XCTestCase {
    private func indent(css: String) -> CGFloat {
        let text = NSMutableAttributedString(string: "Synthetic paragraph.\n")
        EpubParagraphPresentation.applyStructuralParagraphStyles(
            to: text, html: "<p>Synthetic paragraph.</p>", css: css, bodyFontSize: 16)
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        return style?.firstLineHeadIndent ?? 0
    }

    func testRuleAfterStatementsAndCommentsSurvives() {
        for prefix in ["@charset \"utf-8\";", "@namespace url(http://www.w3.org/1999/xhtml);",
                       "@import 'other.css';", "/* publisher */"] {
            XCTAssertEqual(indent(css: "\(prefix)\np { text-indent: 24pt }"), 24, prefix)
        }
    }

    func testMediaBlocks() {
        XCTAssertEqual(indent(css: "p { text-indent: 24pt }\n@media print { p { text-indent: 90pt } }"), 24)
        XCTAssertEqual(indent(css: "@media screen { p { text-indent: 24pt } }"), 24)
    }

    func testImportantLengthIsRead() {
        XCTAssertEqual(indent(css: "p { text-indent: 24pt !important }"), 24)
    }
}
