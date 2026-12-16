#if os(macOS)
import AppKit
import Combine
import OSLog
import XCTest
@testable import EpubToMp3

@MainActor
final class MacPlayerBarAccessibilityTests: XCTestCase {
    func testVisiblePlayerRemainsReachableAcrossLibraryAndSettings() async throws {
        let fixture = try PlayerAccessibilityFixture(hasSnapshot: true)
        defer { fixture.cleanup() }
        try await fixture.activateIfRequested()
        let bar = try fixture.bar()
        XCTAssertFalse(bar.isHidden)
        try fixture.assertCurrentAccessibleContent(includes: bar)
        let previous = fixture.detail.accessibilityChildren()?.compactMap { $0 as? NSView }
            .first { $0 !== bar }
        fixture.root.showSettings(nil)
        fixture.window.layoutIfNeeded()
        try fixture.assertCurrentAccessibleContent(includes: bar)
        XCTAssertFalse((fixture.detail.accessibilityChildren() ?? []).contains {
            ($0 as? NSView) === previous
        }, "Retired content must not remain in the accessibility tree")
        fixture.root.focusLibrarySearch(nil)
        fixture.window.layoutIfNeeded()
        try fixture.assertCurrentAccessibleContent(includes: bar)
        try fixture.captureIfRequested(name: "visible-persistent-player-accessibility", test: self)
    }

    func testCoverSizeConstraintsYieldToTheCollapsedBarHeight() throws {
        let fixture = try PlayerAccessibilityFixture(hasSnapshot: true)
        defer { fixture.cleanup() }
        let cover = try XCTUnwrap(PlayerAccessibilityFixture.descendants(try fixture.bar()).compactMap { $0 as? NSImageView }
            .first { $0.constraints.contains { $0.constant == 44 && type(of: $0) == NSLayoutConstraint.self } })
        let sizes = cover.constraints.filter { $0.constant == 44 && type(of: $0) == NSLayoutConstraint.self }
        XCTAssertEqual(sizes.count, 2, sizes.map { "\($0.firstAttribute.rawValue)@\($0.priority.rawValue) \($0)" }.joined(separator: " | "))
        for size in sizes { XCTAssertLessThan(size.priority, .required, "a required 44pt cover conflicts with the 0pt collapsed bar") }
    }

    func testCollapsedBarHeightDoesNotBreakAnyConstraint() throws {
        let suite = "MacPlayerBarCollapsed.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defer { player.stop() }
        let bar = MacPlayerBarViewController(player: player,
            library: LibraryStore(defaults: defaults, defaultsKey: "library"),
            onStartPlayback: {}, onShowFullPlayer: {})
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        bar.view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(bar.view)
        NSLayoutConstraint.activate([
            bar.view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            bar.view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            bar.view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            bar.view.heightAnchor.constraint(equalToConstant: 0),
        ])
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let mark = store.position(date: Date())
        bar.setCollapsed(false)
        host.layoutSubtreeIfNeeded()
        let broken = try store.getEntries(at: mark).filter { $0.composedMessage.contains("Unable to simultaneously satisfy constraints") }
        XCTAssertTrue(broken.isEmpty, broken.map(\.composedMessage).joined(separator: "\n"))
    }

    func testReaderErrorReplacesContentWithoutLosingPersistentPlayer() async throws {
        let fixture = try PlayerAccessibilityFixture(hasSnapshot: true)
        defer { fixture.cleanup() }
        let bar = try fixture.bar()
        fixture.root.showReader(bookID: "missing-accessibility-book-\(UUID().uuidString)")
        await Task.yield()
        fixture.window.layoutIfNeeded()
        try fixture.assertCurrentAccessibleContent(includes: bar)
        fixture.root.focusLibrarySearch(nil)
        fixture.window.layoutIfNeeded()
        try fixture.assertCurrentAccessibleContent(includes: bar)
    }

    func testOpenReaderDoesNotCoverTheVisiblePlayerBar() async throws {
        let fixture = try PlayerAccessibilityFixture(hasSnapshot: true)
        defer { fixture.cleanup() }
        let bar = try fixture.bar()
        fixture.root.showReader(bookID: "missing-covering-book-\(UUID().uuidString)")
        await Task.yield()
        fixture.window.layoutIfNeeded()
        XCTAssertFalse(bar.isHidden)
        XCTAssertGreaterThan(bar.frame.height, 0)
        let reader = try XCTUnwrap(fixture.detail.subviews.first { $0 !== bar })
        let overlap = reader.frame.intersection(bar.frame)
        XCTAssertTrue(overlap.isEmpty, "The reader must end where the player bar starts, overlap: \(overlap)")
        let center = NSPoint(x: bar.frame.midX, y: bar.frame.midY)
        let hit = fixture.detail.hitTest(fixture.detail.convert(center, to: fixture.detail.superview))
        XCTAssertTrue(hit?.isDescendant(of: bar) == true,
                      "A click on the player bar must reach it, got \(String(describing: hit))")
    }

    func testEmptyLibraryDoesNotExposeCollapsedPlayer() throws {
        let fixture = try PlayerAccessibilityFixture(hasSnapshot: false)
        defer { fixture.cleanup() }
        let bar = try fixture.bar()
        XCTAssertTrue(bar.isHidden)
        XCTAssertFalse((fixture.detail.accessibilityChildren() ?? []).contains { ($0 as? NSView) === bar })
    }
}

/// The bar shows whole seconds, so the 250 ms playback clock must not redraw it on every tick.
@MainActor
final class MacPlayerBarRefreshRateTests: XCTestCase {
    func testClockTicksRefreshTheBarOnlyWhenTheShownTimeChanges() async throws {
        let suite = "MacPlayerBarRefresh.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let originalRate = player.rate
        defer { player.setRate(originalRate); player.stop() }
        player.setRate(.x100)
        let controller = MacPlayerBarViewController(player: player,
            library: LibraryStore(defaults: defaults, defaultsKey: "library"),
            onStartPlayback: {}, onShowFullPlayer: {})
        controller.loadViewIfNeeded()
        player.playbackClock.update(positionSeconds: 0, durationSeconds: 600)
        player.scheduleTransportPublication()
        try await Task.sleep(nanoseconds: 50_000_000)
        let before = controller.refreshCount

        // Five seconds of playback at the observer's four ticks per second.
        for tick in 1...20 {
            player.playbackClock.update(positionSeconds: Double(tick) * 0.25)
            player.scheduleTransportPublication()
            try await Task.sleep(nanoseconds: 5_000_000)
        }

        let perSecond = Double(controller.refreshCount - before) / 5
        XCTAssertLessThanOrEqual(perSecond, 1.2, "one refresh per displayed second")
        XCTAssertGreaterThan(controller.refreshCount, before, "the remaining time must still advance")
    }
}

@MainActor
private final class PlayerAccessibilityFixture {
    private let suite = "MacPlayerAccessibility.\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let player: AudioPlayer
    private let keys = [ReaderSessionState.currentlyReadingBookIDKey, AudioPlayer.currentBookIDDefaultsKey,
                        AudioPlayer.readerCurrentChapterIndexDefaultsKey, AudioPlayer.readerCurrentPageRatioDefaultsKey,
                        AudioPlayer.readerCurrentSentenceIdDefaultsKey, "readerWarmBookIDs.v1"]
    private let saved: [Any?]
    private let policy: NSApplication.ActivationPolicy
    let root: MacAppKitRootController
    let window: NSWindow
    var detail: NSView { root.splitViewItems[1].viewController.view }

    init(hasSnapshot: Bool) throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        if hasSnapshot {
            player.playbackSnapshotChanged(try JSONDecoder().decode(JobSnapshot.self, from:
                Data(#"{"jobId":"accessibility-fixture","state":"failed","bookTitle":"Accessibility fixture","error":"Unavailable fixture voice"}"#.utf8)))
        }
        root = MacAppKitRootController(settings: AppSettings(defaults: defaults),
            library: LibraryStore(defaults: defaults, defaultsKey: "library"), player: player,
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks"),
            playerPresentation: PlayerPresentation(defaults: defaults))
        policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.regular)
        window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1000, height: 700),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = root
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        root.view.layoutSubtreeIfNeeded()
    }

    func bar() throws -> NSView {
        try XCTUnwrap(detail.subviews.first { view in
            Self.descendants(view).contains {
                ($0 as? NSButton)?.action == NSSelectorFromString("togglePlayback")
            }
        })
    }

    func assertCurrentAccessibleContent(includes bar: NSView, file: StaticString = #filePath, line: UInt = #line) throws {
        let children = (detail.accessibilityChildren() ?? []).compactMap { $0 as? NSView }
        XCTAssertEqual(children.count, 2, file: file, line: line)
        XCTAssertEqual(children.filter { $0 === bar }.count, 1,
                       "The explicit accessibility tree must include the persistent player once", file: file, line: line)
        XCTAssertTrue(children.allSatisfy { $0.superview === detail }, file: file, line: line)
        let play = try XCTUnwrap(Self.descendants(bar).compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString("togglePlayback") }, file: file, line: line)
        let cell = try XCTUnwrap(play.cell, file: file, line: line)
        XCTAssertTrue(Self.accessibleElements(detail).contains { ($0 as? NSCell) === cell },
                      "The actual transport cell must be reachable through accessibility children", file: file, line: line)
        XCTAssertEqual(cell.accessibilityRole(), .button, file: file, line: line)
        let label = try XCTUnwrap(cell.accessibilityLabel(), file: file, line: line)
        // AppKit can lowercase the localized SF Symbol label on the cell.
        XCTAssertEqual(label.localizedCaseInsensitiveCompare(L10n.string("player.play")), .orderedSame,
                       file: file, line: line)
    }

    func activateIfRequested() async throws {
        guard ProcessInfo.processInfo.environment["EPUB_MAC_PLAYER_GUI_ACCEPTANCE"] == "1" else { return }
        let activation = NSWorkspace.OpenConfiguration()
        activation.activates = true
        activation.createsNewApplicationInstance = false
        let running = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: activation)
        XCTAssertEqual(running.processIdentifier, ProcessInfo.processInfo.processIdentifier)
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, ProcessInfo.processInfo.processIdentifier)
    }

    func captureIfRequested(name: String, test: XCTestCase) throws {
        guard ProcessInfo.processInfo.environment["EPUB_MAC_PLAYER_GUI_ACCEPTANCE"] == "1" else { return }
        let bar = try bar()
        XCTAssertGreaterThan(bar.visibleRect.height, 0)
        let content = try XCTUnwrap(window.contentView)
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])),
                                       uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    func cleanup() {
        LocalFulltextCache.cancelPrewarming()
        player.stop()
        window.orderOut(nil); window.contentViewController = nil; window.close()
        for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        NSApp.setActivationPolicy(policy)
    }

    static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private static func accessibleElements(_ view: NSView) -> [Any] {
        // AppKit exposes NSButtonCell objects as leaf accessibility elements.
        [view] + (view.accessibilityChildren() ?? []).flatMap { child -> [Any] in
            if let childView = child as? NSView { return accessibleElements(childView) }
            return [child]
        }
    }
}

/// PARITY-MAC-READER-4: the Mac full player offers the same controls as the iPhone full player.
@MainActor
final class MacFullPlayerParityTests: XCTestCase {
    func testMacFullPlayerShowsTimeAtTheChosenSpeed() async throws {
        let suite = "MacFullPlayerSpeed.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let originalRate = player.rate
        defer { player.setRate(originalRate); player.stop() }
        player.setRate(.x150)
        let controller = MacFullPlayerViewController(player: player,
            library: LibraryStore(defaults: defaults, defaultsKey: "library"),
            presentation: PlayerPresentation(defaults: defaults), onStartPlayback: {})
        func view(_ identifier: String, in root: NSView) -> NSView? {
            if root.accessibilityIdentifier() == identifier { return root }
            return root.subviews.lazy.compactMap { view(identifier, in: $0) }.first
        }
        let slider = try XCTUnwrap(view("fullPlayer.progress", in: controller.view) as? NSSlider)
        let elapsed = try XCTUnwrap(view("fullPlayer.elapsed", in: controller.view) as? NSTextField)
        let remaining = try XCTUnwrap(view("fullPlayer.remaining", in: controller.view) as? NSTextField)

        player.playbackClock.update(positionSeconds: 15, durationSeconds: 30)
        try await pollUntil { elapsed.stringValue == "0:10" }

        XCTAssertEqual(elapsed.stringValue, "0:10")
        XCTAssertEqual(remaining.stringValue, "−0:10")
        XCTAssertEqual(slider.doubleValue / slider.maxValue, 0.5, accuracy: 0.001, "The slider stays proportional")
    }

    func testMacFullPlayerSleepTimerMenuStartsAndStopsTheTimer() throws {
        let suite = "MacFullPlayerSleep.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defer { player.setSleepTimer(seconds: 0); player.stop() }
        let controller = MacFullPlayerViewController(player: player,
            library: LibraryStore(defaults: defaults, defaultsKey: "library"),
            presentation: PlayerPresentation(defaults: defaults), onStartPlayback: {})
        func popUp(in view: NSView) -> NSPopUpButton? {
            if let popUp = view as? NSPopUpButton,
               popUp.accessibilityIdentifier() == "fullPlayer.sleepTimer" { return popUp }
            return view.subviews.lazy.compactMap(popUp(in:)).first
        }
        let menu = try XCTUnwrap(popUp(in: controller.view)?.menu)

        menu.performActionForItem(at: menu.indexOfItem(withTag: 15))
        XCTAssertEqual(player.sleepTimerRemaining, 15 * 60, accuracy: 5)

        menu.performActionForItem(at: menu.indexOfItem(withTitle: L10n.string("player.sleepTimerOption.off")))
        XCTAssertEqual(player.sleepTimerRemaining, 0)
    }

    func testMacPlayerBarPreviousAndNextAskThePlayerToChangeChapter() throws {
        let suite = "MacPlayerBarChapters.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defer { player.stop() }
        let bar = MacPlayerBarViewController(player: player,
            library: LibraryStore(defaults: defaults, defaultsKey: "library"),
            onStartPlayback: {}, onShowFullPlayer: {})
        var jumps = 0
        let observation = player.narrationJumps.sink { jumps += 1 }
        defer { observation.cancel() }
        func buttons(_ view: NSView) -> [NSButton] {
            (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
        }

        for label in ["player.previousChapter", "player.nextChapter"] {
            let button = try XCTUnwrap(buttons(bar.view).first { $0.accessibilityLabel() == L10n.string(label) })
            NSApp.sendAction(try XCTUnwrap(button.action), to: button.target, from: button)
        }

        XCTAssertEqual(jumps, 2)
    }

    /// APPLE-GO-TO-READING-REVEALS-PLACE: the reader is positioned while the player still covers it.
    func testMacGoToReadingPositionsTheReaderBeforeClosingThePlayer() throws {
        let suite = "MacFullPlayerGoToReading.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("playing-book", forKey: AudioPlayer.currentBookIDDefaultsKey)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defer { player.stop() }
        let presentation = PlayerPresentation(defaults: defaults)
        presentation.showFullPlayer()
        var coveredWhenPositioned: [Bool] = []
        let controller = MacFullPlayerViewController(player: player,
            library: LibraryStore(defaults: defaults, defaultsKey: "library"),
            presentation: presentation, onStartPlayback: {},
            onGoToReading: { _ in coveredWhenPositioned.append(presentation.showingFullPlayer) })
        func button(in view: NSView) -> NSButton? {
            if let button = view as? NSButton,
               button.accessibilityIdentifier() == "fullPlayer.goToReading" { return button }
            return view.subviews.lazy.compactMap(button(in:)).first
        }
        let goTo = try XCTUnwrap(button(in: controller.view))

        NSApp.sendAction(try XCTUnwrap(goTo.action), to: goTo.target, from: goTo)

        XCTAssertEqual(coveredWhenPositioned, [true])
        XCTAssertFalse(presentation.showingFullPlayer)
    }

    func testMacFullPlayerOffersTheiPhoneControls() throws {
        let suite = "MacFullPlayerParity.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defer { player.stop() }
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from:
            Data(#"{"jobId":"full-player-parity","state":"completed","bookTitle":"Synthetic parity"}"#.utf8)))
        let controller = MacFullPlayerViewController(player: player,
            library: LibraryStore(defaults: defaults, defaultsKey: "library"),
            presentation: PlayerPresentation(defaults: defaults), onStartPlayback: {})

        func control(_ identifier: String, in view: NSView) -> NSControl? {
            if let control = view as? NSControl, control.accessibilityIdentifier() == identifier { return control }
            return view.subviews.lazy.compactMap { control(identifier, in: $0) }.first
        }
        let identifiers = ["fullPlayer.skipBack", "fullPlayer.skipForward", "fullPlayer.playbackRateButton",
                           "fullPlayer.sleepTimer", "fullPlayer.tableOfContents", "fullPlayer.goToReading"]
        let missing = identifiers.filter { control($0, in: controller.view) == nil }
        XCTAssertEqual(missing, [], "Controls the iPhone full player has")
        guard missing.isEmpty else { return }

        for identifier in ["fullPlayer.skipBack", "fullPlayer.skipForward",
                           "fullPlayer.tableOfContents", "fullPlayer.goToReading"] {
            let button = try XCTUnwrap(control(identifier, in: controller.view) as? NSButton)
            XCTAssertNotNil(button.action, "\(identifier) must be wired")
            XCTAssertFalse((button.accessibilityLabel() ?? "").isEmpty, "\(identifier) needs a label")
        }
        let rate = try XCTUnwrap(control("fullPlayer.playbackRateButton", in: controller.view) as? NSPopUpButton)
        let faster = try XCTUnwrap(rate.itemTitles.firstIndex(of: "1.5x"))
        try XCTUnwrap(rate.menu).performActionForItem(at: faster)
        XCTAssertEqual(player.rate, .x150)

        let sleep = try XCTUnwrap(control("fullPlayer.sleepTimer", in: controller.view) as? NSPopUpButton)
        let options = ["off", "5", "15", "30", "45", "60"].map { L10n.string("player.sleepTimerOption.\($0)") }
        XCTAssertEqual(sleep.itemTitles.filter { options.contains($0) }, options)
    }
}
#endif
