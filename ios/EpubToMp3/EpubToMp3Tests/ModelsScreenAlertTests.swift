#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

/// P0 regression: tapping the default voice on the Models screen crashed the app (UIKit throws when an alert
/// has two cancel actions; the sheet and `SettingsAlertPresentation.actionSheet` each added one).
@MainActor
final class ModelsScreenAlertTests: XCTestCase {
    private func makeController() throws -> (ModelsScreenController, UserDefaults, String) {
        let name = "models-alert-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let controller = ModelsScreenController(settings: AppSettings(defaults: defaults),
                                                source: ModelsByLanguageModelTests.FakeSource(),
                                                termsAcceptance: SpeechModelTermsAcceptanceStore(defaults: defaults))
        controller.loadViewIfNeeded()
        return (controller, defaults, name)
    }

    private func cancelCount(_ alert: UIAlertController) -> Int { alert.actions.filter { $0.style == .cancel }.count }

    /// The voice is chosen per language and per book: the root keeps no global voice control.
    func testRootHasNoGlobalVoiceControls() throws {
        let (controller, defaults, name) = try makeController()
        defer { defaults.removePersistentDomain(forName: name) }
        let table: UITableView = controller.tableView
        let rows = (0..<controller.tableView(table, numberOfRowsInSection: 0)).map {
            controller.tableView(table, cellForRowAt: IndexPath(row: $0, section: 0))
        }
        XCTAssertEqual(rows.compactMap(\.accessibilityIdentifier), ["settings.tts.silenceTrim", "models.languages"])
        XCTAssertEqual(rows.count, 5, "Two fallback switches, the footnote switch, silence trimming and the language list")
        XCTAssertFalse(rows.flatMap { $0.contentView.subviews }.contains { ($0 as? UIButton)?.menu != nil })
        XCTAssertNil(controller.tableView(table, titleForHeaderInSection: 0))
        XCTAssertNil(controller.tableView(table, titleForFooterInSection: 0))
    }

    func testActionSheetNeverAddsASecondCancel() throws {
        let (controller, defaults, name) = try makeController()
        defer { defaults.removePersistentDomain(forName: name) }
        let alert = UIAlertController(title: "t", message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "one", style: .default))
        alert.addAction(UIAlertAction(title: "own cancel", style: .cancel))
        SettingsAlertPresentation.actionSheet(alert, on: controller, tableView: controller.tableView,
                                              source: IndexPath(row: 0, section: 0))
        XCTAssertEqual(cancelCount(alert), 1)
        XCTAssertEqual(alert.actions.count, 2)
    }

    func testTheOnlineVoiceRowPlaysItsSampleOnceOnlineVoicesAreAllowed() async throws {
        var rendered: [(String, String)] = []
        let audition = VoiceAuditionController(renderer: { selection, language in
            rendered.append((selection.engine, language))
            throw CocoaError(.fileReadUnknown)
        })
        try await withOnlineVoiceRow(consent: true, audition: audition) { _ in
            for _ in 0..<60 where rendered.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
            XCTAssertEqual(rendered.map(\.0), ["edge"])
            XCTAssertEqual(rendered.map(\.1), ["pt"])
            XCTAssertTrue(audition.requestedOnlineFallback, "the consent reaches the renderer")
        }
    }

    func testTheOnlineVoiceSampleWithoutConsentExplainsWhyAndRendersNothing() async throws {
        var renders = 0
        let audition = VoiceAuditionController(renderer: { _, _ in
            renders += 1
            throw CocoaError(.fileReadUnknown)
        })
        try await withOnlineVoiceRow(consent: false, audition: audition) { controller in
            for _ in 0..<60 where controller.presentedViewController == nil {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            let alert = try XCTUnwrap(controller.presentedViewController as? UIAlertController, "a notice is shown")
            XCTAssertEqual(alert.message, L10n.string("models.consent.message"))
            XCTAssertEqual(renders, 0)
        }
    }

    /// The chosen row shows a checkmark instead of the info button, so its tap opens the same actions.
    func testTappingTheChosenPiperVoiceOpensItsActions() async throws {
        try await tapChosenRow("piper:pt_BR-faber-medium", consent: false) { controller, model in
            try assertActionSheet(on: controller, offering: model)
        }
    }

    func testTappingTheChosenOnlineVoiceOpensItsActions() async throws {
        try await tapChosenRow("edge:pt", consent: true) { controller, model in
            try assertActionSheet(on: controller, offering: model)
        }
    }

    func testTappingTheChosenOnlineVoiceWithoutConsentStillExplainsIt() async throws {
        try await tapChosenRow("edge:pt", consent: false) { controller, _ in
            let alert = try XCTUnwrap(controller.presentedViewController as? UIAlertController)
            XCTAssertEqual(alert.preferredStyle, .alert)
            XCTAssertEqual(alert.message, L10n.string("models.consent.message"))
        }
    }

    private func assertActionSheet(on controller: UIViewController, offering model: ModelsByLanguageModel) throws {
        let sheet = try XCTUnwrap(controller.presentedViewController as? UIAlertController, "the actions are offered")
        XCTAssertEqual(sheet.preferredStyle, .actionSheet)
        XCTAssertTrue(sheet.actions.contains { $0.title == model.title(of: .useAutomatic, in: "pt") })
        XCTAssertNotNil(model.state.section(for: "pt")?.chosen, "the tap alone keeps the choice")
    }

    /// Chooses `rowID` for Portuguese, then taps its row on the voice page.
    private func tapChosenRow(_ rowID: String, consent: Bool,
                              _ body: (ModelsScreenController, ModelsByLanguageModel) throws -> Void) async throws {
        let name = "models-chosen-tap-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.allowOnlineAudioFallback = consent
        let model = ModelsByLanguageModel(source: ModelsByLanguageModelTests.FakeSource(), settings: settings,
            terms: SpeechModelTermsAcceptanceStore(defaults: defaults), systemVoiceLanguages: { [] })
        await model.load()
        let unchosen = try XCTUnwrap(model.state.section(for: "pt")?.rows.first { $0.id == rowID })
        settings.selectLanguageModel(unchosen.selection, for: "pt")
        for _ in 0..<60 where model.state.section(for: "pt")?.rows.first(where: { $0.id == rowID })?.isChosen != true {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let controller = ModelsScreenController(sharing: model, settings: settings, onlyLanguage: "pt")
        let window = try await show(controller)
        defer { window.isHidden = true }

        let table: UITableView = controller.tableView
        let path = (1..<controller.numberOfSections(in: table)).lazy.flatMap { section in
            (0..<controller.tableView(table, numberOfRowsInSection: section)).map { IndexPath(row: $0, section: section) }
        }.first { controller.tableView(table, cellForRowAt: $0).accessibilityIdentifier == "models.row.pt.\(rowID)" }
        let chosen = try XCTUnwrap(path)
        XCTAssertEqual(controller.tableView(table, cellForRowAt: chosen).accessoryType, .checkmark)
        controller.tableView(table, didSelectRowAt: chosen)
        for _ in 0..<60 where controller.presentedViewController == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try body(controller, model)
    }

    /// Returns once the screen is in the window: the app drops a sample or an alert asked for before that.
    private func show(_ controller: UIViewController) async throws -> UIWindow {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UINavigationController(rootViewController: controller)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        for _ in 0..<60 where controller.viewIfLoaded?.window == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertNotNil(controller.viewIfLoaded?.window, "the screen is shown")
        return window
    }

    /// Opens the Portuguese voice page and runs the sample action of its Edge row.
    private func withOnlineVoiceRow(consent: Bool, audition: VoiceAuditionController,
                                    _ body: (ModelsScreenController) async throws -> Void) async throws {
        let name = "models-edge-sample-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.allowOnlineAudioFallback = consent
        let model = ModelsByLanguageModel(source: ModelsByLanguageModelTests.FakeSource(), settings: settings,
            terms: SpeechModelTermsAcceptanceStore(defaults: defaults), systemVoiceLanguages: { [] })
        await model.load()
        let controller = ModelsScreenController(sharing: model, settings: settings, onlyLanguage: "pt")
        controller.audition = VoiceAuditionPresentation(audition: audition)
        let window = try await show(controller)
        defer { window.isHidden = true }

        let table: UITableView = controller.tableView
        let cells = (1..<controller.numberOfSections(in: table)).flatMap { section in
            (0..<controller.tableView(table, numberOfRowsInSection: section)).map {
                controller.tableView(table, cellForRowAt: IndexPath(row: $0, section: section))
            }
        }
        let cell = try XCTUnwrap(cells.first { $0.accessibilityIdentifier == "models.row.pt.edge:pt" })
        XCTAssertEqual(cell.accessoryType, .detailButton, "the row menu is reachable")
        XCTAssertTrue(controller.runRowAction(titled: model.libraryState(for: "pt").actionTitle(for: .preview),
                                              rowID: "edge:pt", language: "pt"))
        try await body(controller)
    }
}
#endif
