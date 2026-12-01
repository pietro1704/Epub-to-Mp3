#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

@MainActor
final class ExpandedPlayerTransportTests: XCTestCase {
    /// The button renders the committed transport state, published after the current main-actor turn.
    private func waitForLabel(_ button: UIButton, _ label: String) async throws {
        for _ in 0..<100 where button.accessibilityLabel != label {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func makeController(
        player: AudioPlayer,
        startListening: @escaping () -> Void
    ) throws -> (FullPlayerScreenController, UIButton) {
        let suite = "expanded-transport-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let controller = FullPlayerScreenController(
            player: player,
            library: LibraryStore(defaults: defaults),
            playerPresentation: PlayerPresentation(defaults: defaults),
            settings: AppSettings(defaults: defaults), onStartListening: startListening
        )
        controller.loadViewIfNeeded()
        func descendants(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap(descendants)
        }
        let button = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "fullPlayer.playPause" })
        return (controller, button)
    }

    /// iPhone 16e landscape: only the cover on the left; a one-line title and the existing controls on the right.
    func testLandscapeKeepsOnlyTheCoverOnTheLeft() throws {
        let (controller, playPause) = try makeController(player: AudioPlayer()) {}
        controller.view.frame = CGRect(x: 0, y: 0, width: 844, height: 390)
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        func view(_ identifier: String) throws -> UIView {
            try XCTUnwrap(descendants(controller.view).first { $0.accessibilityIdentifier == identifier }, identifier)
        }
        let title = try XCTUnwrap(view("fullPlayer.bookTitle") as? UILabel)
        title.text = "A synthetic book title that is far too long to fit on a single line of the right column"
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let layout = try XCTUnwrap(descendants(controller.view).first { $0 is FullPlayerLayoutView })
        layout.setNeedsLayout()
        layout.layoutIfNeeded()
        let cover = try XCTUnwrap(layout.subviews.first)
        let coverFrame = cover.convert(cover.bounds, to: controller.view)
        XCTAssertGreaterThanOrEqual(coverFrame.height, layout.bounds.height * 0.8)
        for identifier in ["fullPlayer.bookTitle", "fullPlayer.bookAuthor", "fullPlayer.chapterAndVoice",
                           "fullPlayer.progress", "fullPlayer.elapsed", "fullPlayer.previousChapter"] {
            let element = try view(identifier)
            let container = identifier == "fullPlayer.bookTitle" ? try XCTUnwrap(element.superview) : element
            XCTAssertGreaterThanOrEqual(container.convert(container.bounds, to: controller.view).minX,
                                        coverFrame.maxX, identifier)
        }
        XCTAssertEqual(title.numberOfLines, 1)
        XCTAssertGreaterThanOrEqual(playPause.convert(playPause.bounds, to: controller.view).minX, coverFrame.maxX)
        let progress = try view("fullPlayer.progress")
        XCTAssertLessThanOrEqual(title.convert(title.bounds, to: controller.view).maxY,
                                 progress.convert(progress.bounds, to: controller.view).minY + 0.5)
    }

    func testFirstPlayInvokesListeningInsteadOfOnlyArmingAutoplay() throws {
        let player = AudioPlayer()
        var starts = 0
        let (controller, button) = try makeController(player: player) { starts += 1 }
        withExtendedLifetime(controller) {
            button.sendActions(for: .touchUpInside)
            XCTAssertEqual(starts, 1)
            XCTAssertFalse(player.hasPendingAutoplay, "A resume with no producer is not a listening start")
            XCTAssertFalse(player.hasLoadedAudioQueue)
        }
    }

    func testRepeatedTapDuringPreparationDoesNotStartAnotherConversion() throws {
        let player = AudioPlayer()
        var starts = 0
        let (controller, button) = try makeController(player: player) {
            starts += 1
            player.isConverting = true
        }
        defer { player.isConverting = false }
        withExtendedLifetime(controller) {
            button.sendActions(for: .touchUpInside)
            button.sendActions(for: .touchUpInside)
            XCTAssertEqual(starts, 1)
            XCTAssertTrue(player.hasPendingAutoplay)
        }
    }

    func testPlayPauseControlsTheSameSpeechSessionWithoutStartingAnotherProducer() async throws {
        let synth = SpeechFallbackPlayerTests.FakeSynthesizer()
        let fallback = SpeechFallbackPlayer(
            synthesizer: synth, sessionConfigurator: SpeechFallbackPlayerTests.FakeSpeechAudioSession()
        )
        let player = AudioPlayer(speechFallback: fallback)
        player.playFallbackSpeech(text: "Isolated silent transport fixture")
        defer { fallback.stop() }
        let unrelatedPlayer = AudioPlayer()
        let (controller, button) = try makeController(player: player) {
            XCTFail("An existing speech session must receive transport commands")
        }
        defer { withExtendedLifetime(controller) {} }
        do {
            button.sendActions(for: .touchUpInside)
            XCTAssertFalse(player.isPlaying)
            XCTAssertEqual(synth.pauseCalls, 1)
            try await waitForLabel(button, L10n.string("player.play"))
            XCTAssertEqual(button.accessibilityLabel, L10n.string("player.play"))
            button.sendActions(for: .touchUpInside)
            XCTAssertTrue(player.isPlaying)
            XCTAssertEqual(synth.continueCalls, 1)
            try await waitForLabel(button, L10n.string("player.pause"))
            XCTAssertEqual(button.accessibilityLabel, L10n.string("player.pause"))
            XCTAssertFalse(unrelatedPlayer.isPlaying)
            XCTAssertFalse(unrelatedPlayer.hasPendingAutoplay)
        }
    }
}
#endif
