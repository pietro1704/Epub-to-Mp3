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

    private func indent(html: String, css: String) -> CGFloat {
        let text = NSMutableAttributedString(string: "Synthetic paragraph.\n")
        EpubParagraphPresentation.applyStructuralParagraphStyles(
            to: text, html: html, css: css, bodyFontSize: 16)
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        return style?.firstLineHeadIndent ?? 0
    }

    func testElementWithClassSelectorMatchesOnlyThatElement() {
        let css = "p.indented { text-indent: 24pt }"
        XCTAssertEqual(indent(html: "<p class=\"indented\">Synthetic paragraph.</p>", css: css), 24)
        XCTAssertEqual(indent(html: "<li class=\"indented\">Synthetic paragraph.</li>", css: css), 0)
    }

    func testClassRuleBeatsLaterElementRule() {
        let css = ".flush { text-indent: 0 }\np { text-indent: 24pt }"
        XCTAssertEqual(indent(html: "<p class=\"flush\">Synthetic paragraph.</p>", css: css), 0)
        XCTAssertEqual(indent(html: "<p>Synthetic paragraph.</p>", css: css), 24)
    }

    /// The HTML importer drops `font-variant`, so small capitals reached the reader as plain lowercase.
    func testSmallCapsInAStyleAttributeReachTheRenderedFont() throws {
        let suite = "inline-small-caps-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rendered = NSAttributedString(try XCTUnwrap(EpubHtmlRenderer.render(
            html: "<p>Plain <span style=\"font-variant: small-caps\">short form</span> and <span style='font-variant-caps: small-caps'>long form</span>.</p>"
                + "<p>The text font-variant: small-caps stays.</p>",
            css: nil,
            textSettings: ReaderTextSettings(settings: AppSettings(defaults: defaults)))))
        XCTAssertTrue(rendered.string.contains("Plain short form and long form."), rendered.string)
        XCTAssertTrue(rendered.string.contains("The text font-variant: small-caps stays."), rendered.string)
        func font(_ words: String) throws -> PlatformFont {
            let range = (rendered.string as NSString).range(of: words)
            XCTAssertNotEqual(range.location, NSNotFound, words)
            XCTAssertNil(rendered.attribute(.shadow, at: range.location, effectiveRange: nil), words)
            return try XCTUnwrap(rendered.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont)
        }
        let plain = try font("Plain")
        XCTAssertNotEqual(try font("short form"), plain)
        XCTAssertNotEqual(try font("long form"), plain)
    }

    func testSmallCapsReachTheRenderedFont() throws {
        let suite = "small-caps-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rendered = NSAttributedString(try XCTUnwrap(EpubHtmlRenderer.render(
            html: "<p>Plain <span class=\"lead\">opening words</span></p><div class=\"lead\"><p>Inherited line.</p></div>",
            css: ".lead { font-variant: small-caps; }",
            textSettings: ReaderTextSettings(settings: AppSettings(defaults: defaults)))))
        // Narration highlight and saved passages match the text literally: only the glyphs may change.
        XCTAssertTrue(rendered.string.contains("Plain opening words"), rendered.string)
        XCTAssertTrue(rendered.string.contains("Inherited line."), rendered.string)
        func glyphsChange(_ words: String) throws -> Bool {
            let range = (rendered.string as NSString).range(of: words)
            XCTAssertNotEqual(range.location, NSNotFound, words)
            let drawn = rendered.attributedSubstring(from: range)
            let font = try XCTUnwrap(drawn.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont)
            XCTAssertNil(drawn.attribute(.shadow, at: 0, effectiveRange: nil))
            // The same face and size without its features draws plain lowercase.
            // The system serif has no public name, so it is rebuilt from its design.
            let serif = PlatformFont.systemFont(ofSize: font.pointSize).fontDescriptor.withDesign(.serif)
            let named: PlatformFont? = PlatformFont(name: font.fontName, size: font.pointSize)
            let rebuilt: PlatformFont? = serif.flatMap { PlatformFont(descriptor: $0, size: font.pointSize) }
            let plain = try XCTUnwrap(named ?? rebuilt)
            return abs(drawn.size().width
                - NSAttributedString(string: drawn.string, attributes: [.font: plain]).size().width) > 0.5
        }
        XCTAssertFalse(try glyphsChange("Plain"))
        XCTAssertTrue(try glyphsChange("opening words"))
        XCTAssertTrue(try glyphsChange("Inherited line."))
    }
}
