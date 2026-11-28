#if os(iOS) || os(macOS)
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import XCTest
@testable import EpubToMp3

/// A cover that wraps its picture in SVG, next to plate documents with a plain image.
@MainActor
final class EpubImageOnlyDocumentTests: XCTestCase {
    private let pixel = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==")!

    private func page(_ body: String) -> String {
        "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>x</title></head><body>\(body)</body></html>"
    }

    func testSvgCoverShowsItsPictureAndEveryDocumentKeepsItsChapter() throws {
        let url = try EpubFixture.createWithNavigation(documents: [
            (path: "cover.xhtml", html: page("""
                <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 1 1"><image width="1" height="1" xlink:href="Images/cover.png"/></svg>
                """)),
            (path: "Text/plate.xhtml", html: page("<div><img src=\"../Images/plate.png\" alt=\"\"/></div>")),
            (path: "Text/one.xhtml", html: page("<p>First chapter body.</p>")),
            (path: "Text/two.xhtml", html: page("<p>Second chapter body.</p>")),
            (path: "Text/end.xhtml", html: page("<div><img src=\"../Images/end.png\"/></div>")),
        ], assets: ["Images/cover.png", "Images/plate.png", "Images/end.png"].map { (path: $0, data: pixel) })
        defer { try? FileManager.default.removeItem(at: url) }

        let chapters = EpubFallbackParser.parse(url: url, bookId: "plates").chapters

        XCTAssertEqual(chapters.map { ($0.sourcePath as NSString?)?.lastPathComponent },
                       ["cover.xhtml", "plate.xhtml", "one.xhtml", "two.xhtml", "end.xhtml"])
        let pictures = try chapters.map { attachments(in: try render($0)).count }
        XCTAssertEqual(pictures, [1, 1, 0, 0, 1])
    }

    func testPreparedTextThatStillHoldsAnSvgPictureIsNotReused() throws {
        let id = "stale-svg-\(UUID().uuidString)"
        let stale = EbookFulltext(jobId: id, bookTitle: nil, bookAuthor: nil, chapters: [
            EbookFulltext.Chapter(index: 1, name: nil, sourcePath: "OEBPS/cover.xhtml", text: "x",
                html: "<html><body><svg><image xlink:href=\"cover.png\"/></svg></body></html>", css: nil,
                charCount: 1, segments: nil, resources: nil, footnotes: nil),
        ])
        LocalFulltextCache.save(stale, bookId: id)
        defer { LocalFulltextCache.evict(bookId: id) }
        // An earlier app version left it on disk only.
        LocalFulltextCache.evictInMemoryPayload(bookId: id)

        XCTAssertNil(LocalFulltextCache.read(bookId: id))
    }

    private func render(_ chapter: EbookFulltext.Chapter) throws -> NSAttributedString {
        let suite = "plates-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rendered = try XCTUnwrap(EpubHtmlRenderer.render(html: try XCTUnwrap(chapter.html), css: chapter.css,
            textSettings: ReaderTextSettings(settings: AppSettings(defaults: defaults)), resources: chapter.resources))
        return NSAttributedString(rendered)
    }

    private func attachments(in text: NSAttributedString) -> [Int] {
        var locations: [Int] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil { locations.append(range.location) }
        }
        return locations
    }
}
#endif
