#if canImport(PDFKit)
import XCTest
@testable import EpubToMp3

final class PDFReadingAudioMapInputsTests: XCTestCase {
    /// Each read of a long PDF takes seconds and neither needs the other; Listen waits for both.
    func testNarrationTextAndPageTextsAreReadAtTheSameTime() {
        let pagesStarted = DispatchSemaphore(value: 0)
        var overlapped = false
        let inputs = PDFReadingAudioMap.readInputs(
            metadata: {
                overlapped = pagesStarted.wait(timeout: .now() + 5) == .success
                return Data("narration".utf8)
            },
            pageTexts: {
                pagesStarted.signal()
                return ["page"]
            })
        XCTAssertTrue(overlapped, "the page texts must be read while the narration text is being read")
        XCTAssertEqual(inputs.metadata, Data("narration".utf8))
        XCTAssertEqual(inputs.pageTexts, ["page"])
    }

    func testPagesAreReadAtTheSameTimeAndStayInOrder() {
        let anotherPageStarted = DispatchSemaphore(value: 0)
        let overlapped = DispatchSemaphore(value: 0)
        let texts = PDFReadingAudioMap.readPages(count: 40, workers: 2) {
            { page in
                if page == 1 { anotherPageStarted.signal() }
                if page == 0, anotherPageStarted.wait(timeout: .now() + 5) == .success { overlapped.signal() }
                return "page \(page)"
            }
        }
        XCTAssertEqual(texts, (0..<40).map { "page \($0)" })
        XCTAssertEqual(overlapped.wait(timeout: .now()), .success, "page 1 must be read while page 0 is being read")
    }
}
#endif
