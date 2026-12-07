#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// MAC-16E-PARITY-AUDIT: the iPhone 16e removes a waiting or finished conversion from the
/// queue/history with a per-entry action; macOS offers a Remove button on every entry that
/// is not running.
@MainActor
final class MacConversionQueueRemovalTests: XCTestCase {
    func testEachNonRunningQueueEntryHasARemoveButton() throws {
        let suite = "MacConversionQueueRemoval.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let queue = ConversionQueueStore(defaults: defaults)
        queue.add(id: "done", title: "Finished book", source: "a")
        queue.start("done")
        queue.complete("done", jobID: "job-1")
        queue.add(id: "waiting", title: "Waiting book", source: "b")
        let controller = MacConvertScreenController(
            settings: AppSettings(defaults: defaults), library: LibraryStore(defaults: defaults), queue: queue)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.layoutIfNeeded()
        defer { window.close() }

        let button = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == "convert.queue.remove.waiting" },
                                   "A waiting entry needs a Remove button")
        XCTAssertEqual(button.title, L10n.string("convert.queue.remove"))
        XCTAssertTrue(button.accessibilityLabel()?.contains("Waiting book") == true)
        button.performClick(nil)
        XCTAssertEqual(queue.rows.map(\.id), ["done"])
        XCTAssertNil(descendants(controller.view).first { $0.accessibilityIdentifier() == "convert.queue.remove.waiting" })
        XCTAssertNotNil(descendants(controller.view).first { $0.accessibilityIdentifier() == "convert.queue.remove.done" })
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
#endif
