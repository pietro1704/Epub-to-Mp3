#if DEBUG && canImport(PDFKit)
import PDFKit
import XCTest
@testable import EpubToMp3

/// A long PDF is too big for a launch argument, so a debug launch generates it in place.
final class UITestGeneratedPDFTests: XCTestCase {
    func testGeneratesTheRequestedPagesWithTextThatTellsThemApart() throws {
        let data = UITestGeneratedPDF.data(pages: 1000)
        XCTAssertGreaterThan(data.count, 32 * 1024)
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, 1000)
        let last = try XCTUnwrap(document.page(at: 999)?.string)
        XCTAssertTrue(last.contains("Line 30 of page 1000 follows the synthetic river"), last)
        XCTAssertFalse(last.contains("of page 999 "))
    }

    func testPageCountComesOnlyFromAnIsolatedLaunch() {
        XCTAssertEqual(UITestGeneratedPDF.requestedPages(arguments: ["-uiTestGeneratedPDFSeed", "1000"], isolated: true), 1000)
        XCTAssertNil(UITestGeneratedPDF.requestedPages(arguments: ["-uiTestGeneratedPDFSeed", "1000"], isolated: false))
        XCTAssertNil(UITestGeneratedPDF.requestedPages(arguments: ["-uiTestGeneratedPDFSeed", "5000"], isolated: true))
        XCTAssertNil(UITestGeneratedPDF.requestedPages(arguments: ["-uiTestGeneratedPDFSeed"], isolated: true))
    }
}
#endif
