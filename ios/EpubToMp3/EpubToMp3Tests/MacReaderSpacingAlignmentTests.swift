#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// The iPhone appearance panel offers alignment and line spacing, so the Mac panel must too.
@MainActor
final class MacReaderSpacingAlignmentTests: XCTestCase {
    func testAppearancePanelChangesAlignmentAndLineSpacing() throws {
        let harness = try NativeReaderTestHarness(chapters: [NativeReaderTestHarness.chapter("Synthetic text.")])
        harness.installTeardown(in: self)
        let popover = NSPopover()
        let presentation = MacReaderSettingsPresentation(settings: harness.settings, popover: popover)
        presentation.prepareForTesting()
        let scroll = try scrollView(popover)
        let views = descendants(try XCTUnwrap(scroll.documentView))

        let alignment = try XCTUnwrap(views.compactMap { $0 as? NSPopUpButton }
            .first { $0.accessibilityIdentifier() == "readerSettings.alignment" }, "missing alignment control")
        XCTAssertEqual(alignment.itemTitles, ReaderTextAlignment.allCases.map(\.displayName))
        let target = try XCTUnwrap(ReaderTextAlignment.allCases.first { $0 != harness.settings.readerTextAlignment })
        alignment.selectItem(at: try XCTUnwrap(ReaderTextAlignment.allCases.firstIndex(of: target)))
        XCTAssertTrue(alignment.sendAction(alignment.action, to: alignment.target))
        XCTAssertEqual(harness.settings.readerTextAlignment, target)

        let spacing = try XCTUnwrap(views.compactMap { $0 as? NSSlider }
            .first { $0.accessibilityIdentifier() == "readerSettings.lineSpacing" }, "missing line spacing control")
        spacing.doubleValue = spacing.maxValue
        XCTAssertTrue(spacing.sendAction(spacing.action, to: spacing.target))
        XCTAssertEqual(harness.settings.readerLineSpacing, PointPresetScale.lineSpacing.last)

        let panel = try XCTUnwrap(popover.contentViewController?.view)
        let ok = try XCTUnwrap(descendants(panel).compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == "readerSettings.ok" }, "missing OK")
        ok.performClick(nil)
        XCTAssertFalse(harness.settings.isEditingAppearance, "OK applies the changes")
        XCTAssertEqual(harness.settings.readerTextAlignment, target)
        XCTAssertEqual(harness.settings.readerLineSpacing, PointPresetScale.lineSpacing.last)
    }

    /// The panel opens at its top and every preset slider is wide enough to drag.
    func testAppearancePanelOpensAtTheTopWithUsableSliders() async throws {
        let harness = try NativeReaderTestHarness(chapters: [NativeReaderTestHarness.chapter("Synthetic text.")])
        harness.installTeardown(in: self)
        let popover = NSPopover()
        popover.animates = false
        let presentation = MacReaderSettingsPresentation(settings: harness.settings, popover: popover)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { popover.performClose(nil); window.orderOut(nil); window.close() }
        let anchor = NSButton(frame: NSRect(x: 450, y: 560, width: 40, height: 20))
        try XCTUnwrap(window.contentView).addSubview(anchor)
        window.makeKeyAndOrderFront(nil)
        presentation.showSettings(anchor)
        try await pollUntil { ((try? scrollView(popover))?.frame.height ?? 0) > 300 }
        let scroll = try scrollView(popover)
        popover.contentViewController?.view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(scroll.frame.height, 300, "OK must not squeeze the controls away")
        let views = descendants(try XCTUnwrap(scroll.documentView))

        let sliders = views.compactMap { $0 as? NSSlider }
        XCTAssertFalse(sliders.isEmpty)
        for slider in sliders {
            XCTAssertGreaterThanOrEqual(slider.frame.width, 200, "collapsed \(slider.accessibilityIdentifier())")
        }
        let font = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == "readerSettings.font" })
        XCTAssertTrue(scroll.contentView.bounds.contains(font.convert(font.bounds, to: scroll.contentView)),
                      "the panel must open at its top")
    }

    /// The controls scroll above the pinned OK button.
    private func scrollView(_ popover: NSPopover) throws -> NSScrollView {
        let panel = popover.contentViewController?.view as? NSStackView
        return try XCTUnwrap(panel?.views.lazy.compactMap { $0 as? NSScrollView }.first, "missing scroll view")
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }
}
#endif
