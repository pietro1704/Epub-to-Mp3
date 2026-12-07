#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// MAC-16E-PARITY-AUDIT: the macOS Settings Storage, Advanced and About rows carry
/// the same content as the iPhone 16e Settings screen.
@MainActor
final class MacSettingsIPhoneRowsParityTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        suite = "MacSettingsIPhoneRows.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        try await super.tearDown()
    }

    func testStorageAdvancedAndAboutShowTheIPhoneRows() throws {
        let controller = MacSettingsViewController(settings: AppSettings(defaults: defaults),
                                                   library: LibraryStore(defaults: defaults))
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 900, height: 1600),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 900, height: 1600))
        window.orderFrontRegardless()
        controller.view.layoutSubtreeIfNeeded()
        defer { window.close() }

        let texts = Set(descendants(controller.view).compactMap { $0 as? NSTextField }.map(\.stringValue))
        for key in ["settings.offlineAudio", "settings.ttsCache", "settings.manageDownloadsDescription",
                    "settings.storageFooter", "settings.exportPerformanceDiagnosticsDescription",
                    "settings.bundleIdentifier", "settings.projectOnGithub"] {
            XCTAssertTrue(texts.contains(L10n.string(key)), "Missing iPhone Settings row text \(key)")
        }
        for identifier in ["settings.clearTemporaryAudio", "settings.projectOnGithub"] {
            XCTAssertTrue(descendants(controller.view).contains { $0.accessibilityIdentifier() == identifier },
                          "Missing control \(identifier)")
        }
    }

    func testStorageTotalRowMirrorsStorageUsageLikeTheIPhone() throws {
        let controller = MacSettingsViewController(settings: AppSettings(defaults: defaults),
                                                   library: LibraryStore(defaults: defaults))
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 900, height: 1600),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 900, height: 1600))
        window.orderFrontRegardless()
        controller.view.layoutSubtreeIfNeeded()
        defer { window.close() }
        let fields = descendants(controller.view).compactMap { $0 as? NSTextField }
        XCTAssertTrue(fields.contains { $0.stringValue == L10n.string("settings.storageTotal") },
                      "Missing the Total row title")
        let usage = try XCTUnwrap(fields.first { $0.accessibilityIdentifier() == "settings.storageUsage.value" })
        let total = try XCTUnwrap(fields.first { $0.accessibilityIdentifier() == "settings.storageTotal.value" })
        XCTAssertFalse(total.stringValue.isEmpty)
        XCTAssertEqual(total.stringValue, usage.stringValue)
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
#endif
