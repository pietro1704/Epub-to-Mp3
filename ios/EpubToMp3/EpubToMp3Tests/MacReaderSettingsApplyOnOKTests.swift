#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// The Aa popover must not re-layout the page behind it on every touch: changes apply when OK is clicked.
@MainActor
final class MacReaderSettingsApplyOnOKTests: XCTestCase {
    func testPageWaitsForOK() async throws {
        let id = "mac-aa-ok-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let settings = AppSettings(defaults: defaults)
        let popover = NSPopover()
        let page = NSView()
        let presentation = MacReaderSettingsPresentation(settings: settings, popover: popover, content: { page })
        let button = NSButton(title: "Aa", target: nil, action: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(button)
        window.orderFront(nil)
        defer { popover.close(); window.orderOut(nil); window.close() }

        presentation.showSettings(button)
        XCTAssertTrue(settings.isEditingAppearance, "The page must wait while the popover is open")
        XCTAssertEqual(popover.behavior, .applicationDefined, "Only OK closes the popover")

        settings.readerColumns = 2
        let ok = try XCTUnwrap(find("readerSettings.ok", in: try XCTUnwrap(popover.contentViewController?.view)))
        ok.performClick(nil)
        for _ in 0..<300 where settings.isEditingAppearance || page.alphaValue < 1 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(settings.isEditingAppearance, "OK applies the changes")
        XCTAssertEqual(page.alphaValue, 1, "The text fades back in")
    }

    func testAChangeRevertedBeforeOKAppliesImmediatelyWithoutFading() throws {
        let id = "mac-aa-revert-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let settings = AppSettings(defaults: defaults)
        let popover = NSPopover()
        let page = NSView()
        let presentation = MacReaderSettingsPresentation(settings: settings, popover: popover, content: { page })
        let button = NSButton(title: "Aa", target: nil, action: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(button)
        window.orderFront(nil)
        defer { popover.close(); window.orderOut(nil); window.close() }

        presentation.showSettings(button)
        let original = settings.readerColumns
        settings.readerColumns = original == 1 ? 2 : 1
        settings.readerColumns = original
        let ok = try XCTUnwrap(find("readerSettings.ok", in: try XCTUnwrap(popover.contentViewController?.view)))
        ok.performClick(nil)
        XCTAssertFalse(settings.isEditingAppearance, "Nothing changed, so OK ends the edit at once with no fade")
    }

    private func find(_ identifier: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.accessibilityIdentifier() == identifier { return button }
        if let scroll = view as? NSScrollView, let document = scroll.documentView { return find(identifier, in: document) }
        return view.subviews.lazy.compactMap { self.find(identifier, in: $0) }.first
    }
}
#endif
