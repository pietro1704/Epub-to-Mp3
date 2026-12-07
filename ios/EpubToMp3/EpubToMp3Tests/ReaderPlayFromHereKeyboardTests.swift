#if os(iOS)
import XCTest
import UIKit
@testable import EpubToMp3

/// Choosing "Play from here" in the selection menu must leave no text input holding the first responder and must
/// never raise the software keyboard: the reader text is read-only, and playback starts from the saved anchor.
@MainActor
final class ReaderPlayFromHereKeyboardTests: XCTestCase {
    func testPlayFromHereLeavesNoTextInputFocusedAndRaisesNoKeyboard() async throws {
        let harness = try NativeReaderTestHarness(chapters: [
            NativeReaderTestHarness.chapter("Alpha beta gamma delta epsilon zeta eta theta iota kappa lambda.")
        ])
        harness.installTeardown(in: self)
        harness.showChapter(0)
        let textView = harness.composition.textView
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        window.rootViewController = harness.controller
        window.makeKeyAndVisible()
        harness.controller.view.layoutIfNeeded()
        harness.annotations.installLegacySelectionActions()
        var playbackRequests = 0
        harness.annotations.onPlayFromHere = { _, _, _ in playbackRequests += 1 }
        var keyboardNotifications = 0
        let token = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { _ in keyboardNotifications += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        // As a long press leaves it: the text view owns the first responder with a word selected.
        _ = textView.becomeFirstResponder()
        textView.selectedRange = NSRange(location: 6, length: 4)
        XCTAssertTrue(textView.canPerformAction(Selector(("playFromSelection")), withSender: nil))
        textView.perform(Selector(("playFromSelection")))
        try await Task.sleep(nanoseconds: 1_500_000_000)

        XCTAssertEqual(playbackRequests, 1, "Play from here must request playback once.")
        XCTAssertFalse(textView.isEditable, "The reader text must stay read-only.")
        XCTAssertFalse(textView.isFirstResponder, "Play from here leaves the selection mode.")
        XCTAssertEqual(textView.selectedRange.length, 0, "No selection stays behind the narration.")
        XCTAssertEqual(keyboardNotifications, 0, "Play from here must not raise the software keyboard.")
        XCTAssertNil(UIResponder.currentFirstResponderForTests, "No view may hold the first responder afterwards.")
    }
}

extension UIResponder {
    private static weak var found: UIResponder?
    @objc private func captureFirstResponder() { UIResponder.found = self }
    static var currentFirstResponderForTests: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(captureFirstResponder), to: nil, from: nil, for: nil)
        return found
    }
}
#endif
