#if os(iOS) || os(macOS)
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import XCTest
@testable import EpubToMp3

/// Publisher formatting that lives in a linked stylesheet, as converters write it (class-based spans).
@MainActor
final class EpubLinkedStylesheetTests: XCTestCase {
    private func book() throws -> URL {
        let html = """
        <html xmlns="http://www.w3.org/1999/xhtml"><head>
        <link href="../Styles/book.css" rel="stylesheet" type="text/css"/></head><body>
        <p class="epigraph">Synthetic epigraph line.</p>
        <p>Plain words, <span class="slanted">class slanted words</span>, <span class="heavy">class heavy words</span>, <em>tag slanted words</em>.</p>
        </body></html>
        """
        let css = ".slanted { font-style: italic } .heavy { font-weight: bold } .epigraph { text-align: right }"
        return try EpubFixture.createWithNavigation(documents: [(path: "Text/one.xhtml", html: html)],
                                                    assets: [(path: "Styles/book.css", data: Data(css.utf8))])
    }

    /// Image references are URLs; the ZIP member they name is not percent-encoded.
    func testPercentEncodedImageReferencesLoadTheArchiveMember() throws {
        let html = """
        <html xmlns="http://www.w3.org/1999/xhtml"><body><p>Synthetic text.</p>
        <img src="../Images/first%20map.png"/>
        <img src="../Images/Mapa%C3%A7%C3%A3o.png?size=large#top"/>
        </body></html>
        """
        let pixel = Data([0x89, 0x50, 0x4E, 0x47])
        let url = try EpubFixture.createWithNavigation(
            documents: [(path: "Text/one.xhtml", html: html)],
            assets: [(path: "Images/first map.png", data: pixel), (path: "Images/Mapação.png", data: pixel)])
        defer { try? FileManager.default.removeItem(at: url) }

        let chapter = try XCTUnwrap(EpubFallbackParser.parse(url: url, bookId: "images").chapters.first)

        // The href stays as written so the renderer can match it to the tag.
        XCTAssertEqual(chapter.resources?.map(\.href),
                       ["../Images/first%20map.png", "../Images/Mapa%C3%A7%C3%A3o.png?size=large#top"])
        XCTAssertEqual(chapter.resources?.map(\.mediaType), ["image/png", "image/png"])
    }

    func testPercentEncodedFootnoteFileLoadsTheNote() throws {
        let html = """
        <html xmlns="http://www.w3.org/1999/xhtml"><body>
        <p>Synthetic text.<a href="end%20notes.xhtml#note1">1</a></p></body></html>
        """
        let notes = "<html><body><p id=\"note1\">Synthetic note body.</p></body></html>"
        let url = try EpubFixture.createWithNavigation(
            documents: [(path: "Text/one.xhtml", html: html)],
            assets: [(path: "Text/end notes.xhtml", data: Data(notes.utf8))])
        defer { try? FileManager.default.removeItem(at: url) }

        let chapter = try XCTUnwrap(EpubFallbackParser.parse(url: url, bookId: "notes").chapters.first)

        XCTAssertEqual(chapter.footnotes?.map(\.text), ["Synthetic note body."])
    }

    func testClassStylesFromTheLinkedStylesheetReachTheReader() throws {
        let url = try book()
        defer { try? FileManager.default.removeItem(at: url) }
        let chapter = try XCTUnwrap(EpubFallbackParser.parse(url: url, bookId: "css").chapters.first)
        let suite = "css-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let rendered = try XCTUnwrap(EpubHtmlRenderer.render(html: try XCTUnwrap(chapter.html), css: chapter.css,
            textSettings: ReaderTextSettings(settings: AppSettings(defaults: defaults))))
        let text = NSAttributedString(rendered)

        XCTAssertFalse(traits(of: "Plain words", in: text).italic)
        XCTAssertTrue(traits(of: "tag slanted words", in: text).italic)
        XCTAssertTrue(traits(of: "class slanted words", in: text).italic)
        XCTAssertTrue(traits(of: "class heavy words", in: text).bold)
        let epigraph = (text.string as NSString).range(of: "Synthetic epigraph")
        let paragraph = text.attribute(.paragraphStyle, at: epigraph.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(paragraph?.alignment, .right)
    }

    /// The importer drops small capitals asked for through the `font` shorthand too.
    func testSmallCapsInTheFontShorthandReachTheRenderedFont() throws {
        let suite = "shorthand-small-caps-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let text = NSAttributedString(try XCTUnwrap(EpubHtmlRenderer.render(
            html: "<p>Plain <span class=\"lead\">opening words</span> and <span style=\"font: italic small-caps 1em serif\">inline words</span>.</p>",
            css: ".lead { font: small-caps 1em serif; }",
            textSettings: ReaderTextSettings(settings: AppSettings(defaults: defaults)))))
        XCTAssertTrue(text.string.contains("Plain opening words and inline words."), text.string)
        func hasSmallCaps(_ words: String) -> Bool {
            let range = (text.string as NSString).range(of: words)
            XCTAssertNotEqual(range.location, NSNotFound, words)
            XCTAssertNil(text.attribute(.shadow, at: range.location, effectiveRange: nil), words)
            let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont
            return font?.fontDescriptor.fontAttributes[.featureSettings] != nil
        }
        XCTAssertFalse(hasSmallCaps("Plain"))
        XCTAssertTrue(hasSmallCaps("opening words"))
        XCTAssertTrue(hasSmallCaps("inline words"))
        XCTAssertTrue(traits(of: "inline words", in: text).italic)
    }

    /// `blockquote p`, `.poem p`: the last part names no class, so the ancestors decide.
    func testDescendantSelectorsReachTheParagraphLayout() {
        func indents(_ css: String, html: String = "<div class=\"poem\"><p>First.</p></div><p>Second.</p>") -> [CGFloat] {
            let text = NSMutableAttributedString(string: "First.\nSecond.\n")
            EpubParagraphPresentation.applyStructuralParagraphStyles(to: text, html: html, css: css, bodyFontSize: 16)
            return [0, 7].map {
                (text.attribute(.paragraphStyle, at: $0, effectiveRange: nil) as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
            }
        }
        for css in ["div p { text-indent: 24pt }", ".poem p { text-indent: 24pt }", "div.poem > p { text-indent: 24pt }"] {
            XCTAssertEqual(indents(css), [24, 0], css)
        }
        XCTAssertEqual(indents("p { text-indent: 24pt }\nbody div p { text-indent: 8pt }"), [8, 24])
        XCTAssertEqual(indents("section p { text-indent: 24pt }"), [0, 0])
        XCTAssertEqual(indents("div + p { text-indent: 24pt }"), [0, 24])
        XCTAssertEqual(indents("div > p { text-indent: 24pt }",
                               html: "<div><section><p>First.</p></section></div><p>Second.</p>"), [0, 0])
    }

    /// Right margins and left padding, the block's own and its containers'.
    func testRightMarginsAndLeftPaddingReachTheParagraphLayout() {
        /// `[left, right]` insets of the two paragraphs; the right one is negative, from the trailing edge.
        func edges(_ css: String) -> [[CGFloat]] {
            let text = NSMutableAttributedString(string: "First.\nSecond.\n")
            EpubParagraphPresentation.applyStructuralParagraphStyles(
                to: text, html: "<div class=\"poem\"><p>First.</p></div><p>Second.</p>", css: css, bodyFontSize: 16)
            return [0, 7].map {
                let style = text.attribute(.paragraphStyle, at: $0, effectiveRange: nil) as? NSParagraphStyle
                return [style?.headIndent ?? 0, style?.tailIndent ?? 0]
            }
        }
        XCTAssertEqual(edges("p { margin-right: 24pt }"), [[0, -24], [0, -24]])
        XCTAssertEqual(edges("p { margin: 0 24pt 0 0 }"), [[0, -24], [0, -24]])
        XCTAssertEqual(edges("p { margin: 0 24pt }"), [[24, -24], [24, -24]])
        XCTAssertEqual(edges(".poem { margin-right: 12pt }\np { margin-right: 24pt }"), [[0, -36], [0, -24]])
        XCTAssertEqual(edges("p { padding-left: 24pt }"), [[24, 0], [24, 0]])
        XCTAssertEqual(edges(".poem { padding-left: 24pt }\np { margin-left: 8pt }"), [[32, 0], [8, 0]])
        XCTAssertEqual(edges(".poem { padding: 0 0 0 24pt }"), [[24, 0], [0, 0]])
    }

    /// The importer indents list items for their markers; publisher list padding must not replace that.
    func testListPaddingKeepsTheImportedListIndent() {
        let text = NSMutableAttributedString(string: "Item.\n")
        let imported = NSMutableParagraphStyle()
        imported.headIndent = 36
        text.addAttribute(.paragraphStyle, value: imported, range: NSRange(location: 0, length: text.length))
        EpubParagraphPresentation.applyStructuralParagraphStyles(
            to: text, html: "<ul><li>Item.</li></ul>", css: "ul, li { padding-left: 4pt }", bodyFontSize: 16)
        XCTAssertEqual((text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.headIndent, 36)
    }

    /// Book typography indents every paragraph except the one after a heading or the first in its box.
    func testSiblingAndFirstChildSelectorsReachTheParagraphLayout() {
        func indents(_ rule: String, html: String = "<h2>Title</h2>\n<p>First.</p>\n<p>Second.</p>") -> [CGFloat] {
            let text = NSMutableAttributedString(string: "Title\nFirst.\nSecond.\n")
            EpubParagraphPresentation.applyStructuralParagraphStyles(
                to: text, html: html, css: "p { text-indent: 24pt }\n\(rule) { text-indent: 0 }", bodyFontSize: 16)
            return [6, 13].map {
                (text.attribute(.paragraphStyle, at: $0, effectiveRange: nil) as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
            }
        }
        XCTAssertEqual(indents("h2 + p"), [0, 24])
        XCTAssertEqual(indents("h2+p"), [0, 24])
        XCTAssertEqual(indents("p:first-of-type"), [0, 24])
        XCTAssertEqual(indents("h2 ~ p"), [0, 0])
        XCTAssertEqual(indents("p + p"), [24, 0])
        let boxed = "<h2>Title</h2><div><p>First.</p><p>Second.</p></div>"
        XCTAssertEqual(indents("p:first-child", html: boxed), [0, 24])
        XCTAssertEqual(indents("h2 + div p", html: boxed), [0, 0])
        // An element between them breaks adjacency.
        XCTAssertEqual(indents("h2 + p", html: "<h2>Title</h2><hr/><p>First.</p><p>Second.</p>"), [24, 24])
        // The nearest `div` is not a child of `section`; the outer one is.
        XCTAssertEqual(indents("section > div p",
                               html: "<h2>Title</h2><section><div><div><p>First.</p></div></div></section><p>Second.</p>"),
                       [0, 24])
    }

    /// `#dedication p`: converters mark front matter boxes with ids.
    func testIdSelectorsReachTheParagraphLayout() {
        func insets(_ css: String) -> [[CGFloat]] {
            let text = NSMutableAttributedString(string: "First.\nSecond.\n")
            EpubParagraphPresentation.applyStructuralParagraphStyles(
                to: text, html: "<div data-id=\"other\" id=\"Dedication\"><p id=\"lead\" class=\"a\">First.</p></div><p>Second.</p>",
                css: "p { text-indent: 24pt }\n" + css, bodyFontSize: 16)
            return [0, 7].map {
                let style = text.attribute(.paragraphStyle, at: $0, effectiveRange: nil) as? NSParagraphStyle
                return [style?.firstLineHeadIndent ?? 0, style?.headIndent ?? 0]
            }
        }
        for css in ["#Dedication p { text-indent: 0 }", "div#Dedication > p { text-indent: 0 }",
                    "#lead { text-indent: 0 }", "p#lead.a { text-indent: 0 }"] {
            XCTAssertEqual(insets(css), [[0, 0], [24, 0]], css)
        }
        // An id outranks classes and elements written after it.
        XCTAssertEqual(insets("#lead { text-indent: 0 }\ndiv p.a { text-indent: 9pt }"), [[0, 0], [24, 0]])
        XCTAssertEqual(insets("#Dedication { margin-left: 12pt }"), [[36, 12], [24, 0]])
        for css in ["#other p { text-indent: 0 }", "li#lead { text-indent: 0 }", "#lead.b { text-indent: 0 }"] {
            XCTAssertEqual(insets(css), [[24, 0], [24, 0]], css)
        }
    }

    /// `:last-child`, simple `:not()`, attribute selectors and `!important`.
    func testRareSelectorsAndImportantReachTheParagraphLayout() {
        func insets(_ css: String) -> [[CGFloat]] {
            let text = NSMutableAttributedString(string: "First.\nSecond.\n")
            EpubParagraphPresentation.applyStructuralParagraphStyles(
                to: text, html: "<div data-role=\"front matter\" lang=\"en-US\"><p epub:type=\"bridgehead z\" class=\"a\">First.</p><p>Second.</p></div>",
                css: "p { text-indent: 24pt }\n" + css, bodyFontSize: 16)
            return [0, 7].map {
                let style = text.attribute(.paragraphStyle, at: $0, effectiveRange: nil) as? NSParagraphStyle
                return [style?.firstLineHeadIndent ?? 0, style?.headIndent ?? 0]
            }
        }
        let both: [[CGFloat]] = [[0, 0], [0, 0]]
        let first: [[CGFloat]] = [[0, 0], [24, 0]]
        let second: [[CGFloat]] = [[24, 0], [0, 0]]
        let neither: [[CGFloat]] = [[24, 0], [24, 0]]
        for (selector, expected) in [
            ("p:last-child", second), ("div:last-child p", both), ("p:not(.a)", second),
            ("p:not(:first-child)", second), ("p:not([epub|type])", second), ("p[epub|type]", first),
            ("p[epub|type~=\"z\"]", first), ("[data-role=\"front matter\"] p", both),
            ("div[lang|=en] > p:first-child", first), ("[data-role^=front] > p", both),
            ("div[data-role$='matter'] p", both), ("div[data-role*=\"nt ma\"] p", both),
            ("p[data-x]", neither), ("p[epub|type=z]", neither), ("p:not(p)", neither),
            ("p:not(div p)", neither), ("p:not(:hover)", neither), ("div:first-child p:not(p.a):last-child", second),
        ] {
            XCTAssertEqual(insets("\(selector) { text-indent: 0 }"), expected, selector)
        }
        for (css, expected) in [
            ("p { text-indent: 0 !important }\ndiv p.a { text-indent: 9pt }", both),
            ("div p { text-indent: 9pt ! important; }\n.a { text-indent: 0 }", [[9, 0], [9, 0]]),
            ("p { text-indent: 3pt !important }\n.a { text-indent: 0 !important }", [[0, 0], [3, 0]]),
            ("div > p { margin: 0 12pt !important }\n.a { margin-left: 30pt }", [[36, 12], [36, 12]]),
        ] as [(String, [[CGFloat]])] {
            XCTAssertEqual(insets(css), expected, css)
        }
    }

    /// An inline style loses only to an `!important` rule.
    func testImportantRuleOutranksAnInlineStyle() {
        let text = NSMutableAttributedString(string: "First.\n")
        EpubParagraphPresentation.applyStructuralParagraphStyles(
            to: text, html: "<p style=\"text-indent: 30pt; margin-left: 6pt\">First.</p>",
            css: "p { text-indent: 9pt !important; margin-left: 12pt }", bodyFontSize: 16)
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual([style?.firstLineHeadIndent ?? 0, style?.headIndent ?? 0], [15, 6])
    }

    /// Books opened before the stylesheet was read must be prepared again.
    func testPreparedTextWithoutItsLinkedStylesheetIsNotReused() throws {
        let id = "stale-css-\(UUID().uuidString)"
        let html = #"<html><head><link rel="stylesheet" href="book.css"/></head><body><p>Body</p></body></html>"#
        let stale = EbookFulltext(jobId: id, bookTitle: "Stale", bookAuthor: nil, chapters: [
            .init(index: 1, name: "One", text: "Body", html: html, css: nil, charCount: 4, segments: nil)])
        LocalFulltextCache.save(stale, bookId: id)
        defer { LocalFulltextCache.evict(bookId: id) }
        // An earlier app version left it on disk only.
        LocalFulltextCache.evictInMemoryPayload(bookId: id)

        XCTAssertNil(LocalFulltextCache.read(bookId: id))
    }

    private func traits(of phrase: String, in text: NSAttributedString) -> (italic: Bool, bold: Bool) {
        let range = (text.string as NSString).range(of: phrase)
        guard range.location != NSNotFound else { XCTFail("missing \(phrase)"); return (false, false) }
#if os(iOS)
        let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont
        let traits = font?.fontDescriptor.symbolicTraits ?? []
        return (traits.contains(.traitItalic), traits.contains(.traitBold))
#else
        let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        let traits = font?.fontDescriptor.symbolicTraits ?? []
        return (traits.contains(.italic), traits.contains(.bold))
#endif
    }
}
#endif
