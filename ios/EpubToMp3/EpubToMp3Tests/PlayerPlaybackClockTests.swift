import XCTest
@testable import EpubToMp3

#if os(iOS)
import UIKit

@MainActor
final class PlayerPlaybackClockTests: XCTestCase {
    func testMiniPlayerClockTickDoesNotDecodeArtworkAgain() async throws {
        let suiteName = "PlayerPlaybackClockTests.\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }

        let standard = UserDefaults.standard
        let bookID = "clock-test-\(UUID().uuidString)"
        let keys = [
            ReaderSessionState.currentlyReadingBookIDKey,
            AudioPlayer.currentBookIDDefaultsKey,
        ]
        let previousValues = keys.map { standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previousValues) {
                if let value {
                    standard.set(value, forKey: key)
                } else {
                    standard.removeObject(forKey: key)
                }
            }
        }

        let cover = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let coverData = try XCTUnwrap(cover.pngData())
        let book = BookEntity(
            id: bookID,
            title: "Clock Test",
            bookmark: Data([1]),
            displayFilename: "clock-test.epub",
            addedAt: Date(),
            coverPNG: coverData
        )
        suite.set(try JSONEncoder().encode([book]), forKey: "books")
        standard.set(bookID, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        standard.set(bookID, forKey: AudioPlayer.currentBookIDDefaultsKey)

        let player = AudioPlayer()
        let library = LibraryStore(defaults: suite, defaultsKey: "books")
        XCTAssertEqual(library.books.map(\.id), [bookID])
        XCTAssertEqual(MiniPlayerBarUIKitView.activeBookID(), bookID)
        let miniPlayer = MiniPlayerBarUIKitView()
        miniPlayer.configure(
            player: player,
            playbackClock: player.playbackClock,
            library: library,
            onTap: {}
        )

        // The artwork is decoded off the main thread; only decoded artwork uses aspect fill.
        func decodedCoverView() -> UIImageView? {
            descendants(of: miniPlayer, matching: UIImageView.self)
                .first { $0.contentMode == .scaleAspectFill && $0.image != nil }
        }
        for _ in 0..<100 where decodedCoverView() == nil { await waitForMainQueue() }
        let coverView = try XCTUnwrap(decodedCoverView(), "Expected decoded book artwork")
        let originalCover = try XCTUnwrap(coverView.image)
        let originalCoverData = try XCTUnwrap(originalCover.pngData())

        player.playbackClock.update(positionSeconds: 12, durationSeconds: 180)
        await waitForMainQueue()

        XCTAssertTrue(coverView.image === originalCover)
        XCTAssertEqual(coverView.image?.pngData(), originalCoverData)
    }

    func testPlayerScreenClockTickUpdatesProgressWithoutRebuildingRateMenu() async throws {
        let snapshot = try makeSnapshot()
        let player = AudioPlayer()
        player.setSnapshot(snapshot)
        let controller = PlayerScreenController(
            snapshot: snapshot,
            backendBaseURL: nil,
            player: player
        )
        controller.loadViewIfNeeded()

        let rateButton = try XCTUnwrap(buttonsWithMenus(in: controller.view).first)
        let originalMenu = try XCTUnwrap(rateButton.menu)
        let slider = try XCTUnwrap(descendants(of: controller.view, matching: CompactSlider.self).first)

        player.playbackClock.update(positionSeconds: 18, durationSeconds: 240)
        await waitForMainQueue()

        XCTAssertEqual(slider.value, 18, accuracy: 0.01)
        XCTAssertTrue(rateButton.menu === originalMenu)
    }

    func testFullPlayerClockTickUpdatesProgressWithoutRebuildingMenus() async throws {
        let suiteName = "full-player-clock.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let player = AudioPlayer()
        let controller = FullPlayerScreenController(
            player: player,
            library: LibraryStore(),
            playerPresentation: PlayerPresentation(defaults: defaults),
            settings: AppSettings(defaults: defaults), onStartListening: {}
        )
        controller.loadViewIfNeeded()

        let originalMenus = buttonsWithMenus(in: controller.view).compactMap(\.menu)
        XCTAssertGreaterThanOrEqual(originalMenus.count, 2)
        let sliders = descendants(of: controller.view, matching: CompactSlider.self)
        let slider = try XCTUnwrap(sliders.first)

        player.playbackClock.update(positionSeconds: 24, durationSeconds: 300)
        await waitForMainQueue()

        XCTAssertEqual(slider.value, 24, accuracy: 0.01)
        XCTAssertEqual(buttonsWithMenus(in: controller.view).compactMap(\.menu).count, originalMenus.count)
        for (button, originalMenu) in zip(buttonsWithMenus(in: controller.view), originalMenus) {
            XCTAssertTrue(button.menu === originalMenu)
        }
    }

    func testFullPlayerShowsTimeAtTheChosenSpeed() async throws {
        let suiteName = "full-player-speed.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let originalRate = player.rate
        defer { player.setRate(originalRate) }
        player.setRate(.x150)
        let controller = FullPlayerScreenController(
            player: player, library: LibraryStore(), playerPresentation: PlayerPresentation(defaults: defaults),
            settings: AppSettings(defaults: defaults), onStartListening: {})
        controller.loadViewIfNeeded()
        let elapsed = try XCTUnwrap(descendants(of: controller.view, matching: UILabel.self)
            .first { $0.accessibilityIdentifier == "fullPlayer.elapsed" })
        let remaining = try XCTUnwrap(descendants(of: controller.view, matching: UILabel.self)
            .first { $0.accessibilityIdentifier == "fullPlayer.remaining" })
        let slider = try XCTUnwrap(descendants(of: controller.view, matching: CompactSlider.self).first)

        player.playbackClock.update(positionSeconds: 15, durationSeconds: 30)
        await waitForMainQueue()
        XCTAssertEqual(elapsed.text, PlayerTransportPresentation.formatTime(10))
        XCTAssertEqual(remaining.text, "−" + PlayerTransportPresentation.formatTime(10))
        XCTAssertEqual(slider.value, 15, accuracy: 0.01, "The slider stays in audio time")

        player.setRate(.x100)
        await waitForMainQueue()
        XCTAssertEqual(elapsed.text, PlayerTransportPresentation.formatTime(15), "A speed change rescales at once")
        XCTAssertEqual(remaining.text, "−" + PlayerTransportPresentation.formatTime(15))
    }

    func testPlayerStateUpdatesPreserveSpeedMenusUntilRateChanges() async throws {
        let player = AudioPlayer()
        let snapshot = try makeSnapshot()
        player.setSnapshot(snapshot)
        let suiteName = "speed-menu-\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { suite.removePersistentDomain(forName: suiteName) }
        let library = LibraryStore()
        let full = FullPlayerScreenController(
            player: player, library: library,
            playerPresentation: PlayerPresentation(defaults: suite), settings: AppSettings(defaults: suite),
            onStartListening: {}
        )
        let compact = PlayerScreenController(
            snapshot: snapshot, backendBaseURL: nil, player: player
        )
        full.loadViewIfNeeded()
        compact.loadViewIfNeeded()
        let mini = MiniPlayerBarUIKitView()
        mini.configure(player: player, playbackClock: player.playbackClock, library: library, onTap: {})
        let buttons = [
            try XCTUnwrap(buttonsWithMenus(in: full.view).first),
            try XCTUnwrap(buttonsWithMenus(in: compact.view).first),
            try XCTUnwrap(buttonsWithMenus(in: mini).first),
        ]
        let menus = try buttons.map { try XCTUnwrap($0.menu) }
        player.objectWillChange.send()
        await waitForMainQueue()
        mini.configure(player: player, playbackClock: player.playbackClock, library: library, onTap: {})
        for (button, menu) in zip(buttons, menus) {
            XCTAssertTrue(button.menu === menu, "Unrelated updates must preserve the presented speed menu.")
        }
        player.setRate(.x150)
        await waitForMainQueue()
        for button in buttons {
            let actions = try XCTUnwrap(button.menu).children.compactMap { $0 as? UIAction }
            XCTAssertEqual(actions.filter { $0.state == .on }.map(\.title), ["1.5x"])
        }
    }

    func testMiniPlayerRateMenuTargetsReplacementPlayerAtSameRate() throws {
        let original = AudioPlayer()
        let replacement = AudioPlayer()
        let snapshot = try makeSnapshot()
        original.setSnapshot(snapshot)
        replacement.setSnapshot(snapshot)
        XCTAssertEqual(original.rate, replacement.rate)
        let library = LibraryStore()
        let mini = MiniPlayerBarUIKitView()
        mini.configure(player: original, playbackClock: original.playbackClock, library: library, onTap: {})
        let button = try XCTUnwrap(buttonsWithMenus(in: mini).first)
        let originalMenu = try XCTUnwrap(button.menu)

        mini.configure(player: replacement, playbackClock: replacement.playbackClock, library: library, onTap: {})
        let replacementMenu = try XCTUnwrap(button.menu)
        XCTAssertFalse(replacementMenu === originalMenu, "A new player must receive new menu actions even at the same rate.")
        let action = try XCTUnwrap(replacementMenu.children.compactMap { $0 as? UIAction }.first { $0.title == "1.25x" })
        button.sendAction(action)

        XCTAssertEqual(replacement.rate, .x125)
        XCTAssertEqual(original.rate, .x100, "Reconfiguring must not leave the menu targeting the previous player.")
    }

    private func makeSnapshot() throws -> JobSnapshot {
        let data = Data(#"{"jobId":"playback-clock-test","state":"completed","bookTitle":"Clock Test"}"#.utf8)
        return try JSONDecoder().decode(JobSnapshot.self, from: data)
    }

    private func waitForMainQueue() async {
        try? await Task.sleep(nanoseconds: 20_000_000)
    }

    private func buttonsWithMenus(in root: UIView) -> [UIButton] {
        descendants(of: root, matching: UIButton.self).filter { $0.menu != nil }
    }

    private func descendants<View: UIView>(of root: UIView, matching type: View.Type) -> [View] {
        var result: [View] = []
        if let match = root as? View {
            result.append(match)
        }
        for child in root.subviews {
            result.append(contentsOf: descendants(of: child, matching: type))
        }
        return result
    }
}
#endif
