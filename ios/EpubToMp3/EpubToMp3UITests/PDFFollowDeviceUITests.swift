import Foundation
import XCTest

#if DEBUG
/// A short synthetic PDF narrated with the system voice, in an isolated launch: nothing of the real library,
/// models or settings is read or written. Covers FOLLOW-NO-FORCED-RETURN (a manual page turn is kept while
/// narrating, an icon button resumes following) and PDF-FOLLOW-DRIFT-RESYNC (after resuming, the reader stays on the
/// narrated page). The narration is a few seconds long, so the app is closed as soon as the checks are done.
@MainActor
final class PDFFollowDeviceUITests: XCTestCase {
    func testManualPageTurnIsKeptWhileNarratingAndTheButtonResumesFollowing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestTextPDFSeed", Self.fixturePDF().base64EncodedString(), "-uiTestIsolatedSettings",
            "-uiTestResetActiveReader", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-uiTestReaderLayout", "paginated", "-uiTestReaderShowPageNumbers", "-reader.recentTool.v1", "listen"
        ]
        app.launch()
        defer { app.terminate() }

        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        let tile = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "library.bookTile.", Self.bookTitle)).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "The isolated launch must import only the synthetic fixture")
        tile.tap()
        let pdf = app.descendants(matching: .any)["reader.pdf"].firstMatch
        XCTAssertTrue(pdf.waitForExistence(timeout: 12))
        XCTAssertTrue(wait { (pdf.value as? String) == "1 of 2" })

        let listen = app.navigationBars.buttons["reader.listen"].firstMatch
        XCTAssertTrue(listen.waitForExistence(timeout: 5))
        listen.tap()
        let useSystemVoice = app.alerts.buttons["Listen with the system voice"].firstMatch
        let resume = app.buttons["reader.resumeFollowing"].firstMatch
        XCTAssertTrue(wait(timeout: 35) {
            if useSystemVoice.exists && useSystemVoice.isHittable { useSystemVoice.tap() }
            return app.buttons["miniPlayer.playPause"].firstMatch.label == "Pause"
        }, "The narration must start")
        XCTAssertFalse(resume.exists, "Following is active: no resume button")

        pdf.swipeLeft()
        XCTAssertTrue(wait { (pdf.value as? String) == "2 of 2" })
        XCTAssertTrue(wait { resume.exists }, "A manual turn pauses following and offers the icon button")
        XCTAssertFalse(wait(timeout: 4) { (pdf.value as? String) != "2 of 2" }, "The reader must not be forced back")
        attach(app, "pdf-follow-paused")

        resume.tap()
        XCTAssertTrue(wait { (pdf.value as? String) == "1 of 2" }, "The button returns to the narrated page")
        XCTAssertTrue(wait { !resume.exists }, "Following again: the button goes away")
        XCTAssertFalse(wait(timeout: 4) { (pdf.value as? String) != "1 of 2" }, "No drift away from the narrated page")
        attach(app, "pdf-follow-resumed")

        let pause = app.buttons["miniPlayer.playPause"].firstMatch
        if pause.exists && pause.label == "Pause" { pause.tap() }
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func wait(timeout: TimeInterval = 6, _ condition: @escaping () -> Bool) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private static let bookTitle = "PDF Follow Device Fixture"

    /// Page one has enough text to be narrated for a while; page two is short.
    private static func fixturePDF() -> Data {
        func contents(lines: Int, text line: String) -> String {
            let text = "BT\n/F1 17 Tf\n28 TL\n60 641 Td\n(\(line)) Tj\n"
                + String(repeating: "T* (\(line)) Tj\n", count: lines - 1) + "ET\n"
            return "<< /Length \(text.utf8.count) >>\nstream\n\(text)endstream"
        }
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /Lang (en-US) >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 540 720] /Resources << /Font << /F1 5 0 R >> >> /Contents 6 0 R >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 540 720] /Resources << /Font << /F1 5 0 R >> >> /Contents 7 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            contents(lines: 14, text: "The first page keeps the narration busy for a while."),
            contents(lines: 3, text: "The second page is only read after the first one."),
            "<< /Title (\(bookTitle)) >>"
        ]
        var bytes = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(bytes.count)
            bytes.append(contentsOf: "\(index + 1) 0 obj\n\(object)\nendobj\n".utf8)
        }
        let crossReference = bytes.count
        bytes.append(contentsOf: "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8)
        for offset in offsets { bytes.append(contentsOf: String(format: "%010d 00000 n \n", offset).utf8) }
        bytes.append(contentsOf: ("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R /Info 8 0 R >>\n"
            + "startxref\n\(crossReference)\n%%EOF\n").utf8)
        return bytes
    }
}
#endif
