#if os(iOS)
import PDFKit
import UIKit
import XCTest
@testable import EpubToMp3

/// IOS-TOC-TAP-OPENS-KEYBOARD: after a PDF search the contents jump must leave no text input focused.
@MainActor
final class PDFSearchThenContentsKeyboardTests: XCTestCase {
    func testContentsJumpAfterASearchLeavesNoFirstResponderTextInput() throws {
        let url = try PdfFixture.createMultiPage(pages: [
            (heading: "First", body: "First passage."),
            (heading: "Second", body: "Second passage.")])
        defer { try? FileManager.default.removeItem(at: url) }
        let document = try XCTUnwrap(PDFDocument(url: url))
        let metadata = try ConverterFFIAdapter().openBook(at: url).metadataJSON
        let suite = "pdf-search-keyboard-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = UIViewController()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        let previousWindow = scene?.windows.first(where: \.isKeyWindow)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        window.rootViewController = host
        let view = ReaderPDFView(frame: window.bounds)
        host.view.addSubview(view)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        let pdf = ReaderPDFPresentation(view: view, bookID: "fixture", defaults: defaults)
        pdf.load(document: document, metadata: metadata)
        view.layoutIfNeeded()

        pdf.promptSearch()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let alert = try XCTUnwrap(host.presentedViewController as? UIAlertController, "Search opens its prompt")
        let ok = try XCTUnwrap(alert.actions.first { $0.style == .default })
        alert.textFields?.first?.text = "Second"
        _ = ok
        let dismissed = expectation(description: "search prompt dismissed")
        host.dismiss(animated: false) { dismissed.fulfill() }
        wait(for: [dismissed], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        pdf.goToChapter(1)
        view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        XCTAssertNil(host.presentedViewController, "No prompt stays after the jump")
        XCTAssertNil(Self.focusedTextInput(in: window), "A contents jump must not leave a text input focused")
    }

    private static func focusedTextInput(in view: UIView) -> UIView? {
        if view is UITextInput, view.isFirstResponder { return view }
        for sub in view.subviews { if let found = focusedTextInput(in: sub) { return found } }
        return nil
    }
}
#endif
