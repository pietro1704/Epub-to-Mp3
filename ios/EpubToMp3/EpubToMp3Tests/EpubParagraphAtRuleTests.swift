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

    /// The HTML importer drops `font-variant`, so small capitals reached the reader as plain lowercase.
    func testSmallCapsReachTheRenderedFont() throws {
        let suite = "small-caps-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rendered = NSAttributedString(try XCTUnwrap(EpubHtmlRenderer.render(
            html: "<p>Plain <span class=\"lead\">opening words</span></p><div class=\"lead\"><p>Inherited line.</p></div>",
            css: ".lead { font-variant: small-caps; }",
            textSettings: ReaderTextSettings(settings: AppSettings(defaults: defaults)))))
        // The reader's fonts have no small-caps glyphs, so lowercase letters become smaller capitals.
        let text = rendered.string as NSString
        func size(at location: Int) throws -> CGFloat {
            try XCTUnwrap(rendered.attribute(.font, at: location, effectiveRange: nil) as? PlatformFont).pointSize
        }
        XCTAssertTrue(rendered.string.contains("Plain OPENING WORDS"), rendered.string)
        XCTAssertTrue(rendered.string.contains("INHERITED LINE."), rendered.string)
        let body = try size(at: text.range(of: "Plain").location)
        XCTAssertLessThan(try size(at: text.range(of: "OPENING").location), body)
        let inherited = text.range(of: "INHERITED").location
        XCTAssertEqual(try size(at: inherited), body, accuracy: 0.1)
        XCTAssertLessThan(try size(at: inherited + 1), body)
        XCTAssertNil(rendered.attribute(.shadow, at: inherited, effectiveRange: nil))
    }
}
