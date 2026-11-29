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
        func hasSmallCaps(_ words: String) throws -> Bool {
            let location = (rendered.string as NSString).range(of: words).location
            XCTAssertNotEqual(location, NSNotFound, words)
            let font = rendered.attribute(.font, at: location, effectiveRange: nil)
            return String(describing: try XCTUnwrap(font as? PlatformFont).fontDescriptor.fontAttributes)
                .contains("CTFeature")
        }
        // The feature must change the drawn glyphs, not just sit on the font.
        let words = (rendered.string as NSString).range(of: "opening words")
        let drawn = rendered.attributedSubstring(from: words)
        let font = try XCTUnwrap(drawn.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont)
        let plainFont = PlatformFont(name: font.fontName, size: font.pointSize)
        let plain = NSAttributedString(string: drawn.string, attributes: [.font: try XCTUnwrap(plainFont)])
        XCTAssertGreaterThan(abs(drawn.size().width - plain.size().width), 0.5)
        XCTAssertNil(drawn.attribute(.shadow, at: 0, effectiveRange: nil))
        XCTAssertFalse(try hasSmallCaps("Plain"))
        XCTAssertTrue(try hasSmallCaps("opening words"))
        XCTAssertTrue(try hasSmallCaps("Inherited line."))
    }
}
