#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

@MainActor
final class MacTtsMissingVoiceAlertTests: XCTestCase {
    func testButtonsMatchTheIOSAlertAndDisabledChoicesAreNotOffered() {
        XCTAssertEqual(MacTtsMissingVoiceAlert.actions(hasRecommended: true, systemAvailable: true),
                       [.recommended, .models, .system, .cancel])
        XCTAssertEqual(MacTtsMissingVoiceAlert.actions(hasRecommended: false, systemAvailable: false), [.models, .cancel])
        XCTAssertEqual(MacTtsMissingVoiceAlert.actions(hasRecommended: false, systemAvailable: true), [.models, .system, .cancel])
    }

    func testTheAlertUsesTheSameLocalizedTextAsIOSAndLeadsToTheModelsScreen() {
        let alert = MacTtsMissingVoiceAlert.makeAlert(language: "pt-BR", recommended: nil, systemAvailable: true)
        XCTAssertEqual(alert.messageText, L10n.string("tts.missingVoice.title"))
        XCTAssertNotEqual(alert.messageText, "tts.missingVoice.title", "The key must exist in every locale")
        let language = Locale.current.localizedString(forIdentifier: "pt-BR") ?? "pt-BR"
        XCTAssertEqual(alert.informativeText, L10n.string("tts.missingVoice.message", language))
        XCTAssertEqual(alert.buttons.map(\.title), [L10n.string("tts.missingVoice.openSettings"),
                                                     L10n.string("tts.missingVoice.system"), L10n.string("common.cancel")])
        XCTAssertEqual(alert.window.accessibilityIdentifier(), "tts.missingVoice.alert")
    }

    func testTheSharedRecoveryDispatchesEachAnswerAndDropsAStaleOne() async {
        let voice = InstalledSpeechVoicePolicy.Voice(identifier: "daniel", name: "Daniel", language: "en-GB", isCompact: true)
        func run(_ action: TtsMissingVoiceRecovery.Action?, current: Bool = true) async -> (String?, [String]) {
            var steps: [String] = []
            let choice: String? = await TtsMissingVoiceRecovery.choose(
                language: "en-GB", snapshot: { nil }, voices: { [voice] }, isCurrent: { current },
                ask: { _ in steps.append("ask"); return action },
                system: { $0.name }, openModels: { _ in steps.append("models") },
                download: { _ in "downloaded" })
            return (choice, steps)
        }
        let system = await run(.system), models = await run(.models), download = await run(.recommended)
        let cancel = await run(.cancel), stale = await run(.system, current: false)
        XCTAssertEqual(system.0, "Daniel")
        XCTAssertNil(models.0)
        XCTAssertEqual(models.1, ["ask", "models"])
        XCTAssertEqual(download.0, "downloaded")
        XCTAssertNil(cancel.0)
        XCTAssertNil(stale.0)
        XCTAssertEqual(stale.1, [])
    }
}
#endif
