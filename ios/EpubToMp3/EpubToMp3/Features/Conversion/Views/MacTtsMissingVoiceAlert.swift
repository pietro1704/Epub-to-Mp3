#if os(macOS)
import AppKit

/// The macOS counterpart of the iOS missing-voice alert: no installed model can read
/// the book's language, so the listener chooses how to continue. Nothing is
/// downloaded without confirmation, and "Download a model" opens the Models screen
/// on the book's language.
@MainActor
enum MacTtsMissingVoiceAlert {
    typealias Action = TtsMissingVoiceRecovery.Action

    /// Buttons in order; the disabled ones are not offered.
    static func actions(hasRecommended: Bool, systemAvailable: Bool) -> [Action] {
        (hasRecommended ? [.recommended] : []) + [.models] + (systemAvailable ? [.system] : []) + [.cancel]
    }

    static func makeAlert(language: String, recommended: SpeechModelSnapshot.Entry?, systemAvailable: Bool) -> NSAlert {
        let languageName = Locale.current.localizedString(forIdentifier: language) ?? language
        var message = L10n.string("tts.missingVoice.message", languageName)
        if let recommended { message += "\n" + L10n.string("tts.missingVoice.recommended", recommended.presentation.modelName) }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.string("tts.missingVoice.title")
        alert.informativeText = message
        for action in actions(hasRecommended: recommended != nil, systemAvailable: systemAvailable) {
            alert.addButton(withTitle: title(for: action))
        }
        alert.window.setAccessibilityIdentifier("tts.missingVoice.alert")
        return alert
    }

    private static func title(for action: Action) -> String {
        switch action {
        case .recommended: return L10n.string("tts.missingVoice.downloadRecommended")
        case .models: return L10n.string("tts.missingVoice.openSettings")
        case .system: return L10n.string("tts.missingVoice.system")
        case .cancel: return L10n.string("common.cancel")
        }
    }

    static func choose(for mismatch: TtsLanguageMismatch, client: SpeechModelLibraryClient = .shared,
                       isCurrent: @escaping () -> Bool) async -> TtsRecoveryAlert.Choice? {
        await TtsMissingVoiceRecovery.choose(
            language: mismatch.language,
            snapshot: { try? await client.recoverySnapshot(language: mismatch.language) },
            isCurrent: isCurrent,
            ask: { offer in
                let systemAvailable = offer.systemVoice != nil
                let alert = makeAlert(language: mismatch.language, recommended: offer.recommended,
                                      systemAvailable: systemAvailable)
                let offered = actions(hasRecommended: offer.recommended != nil, systemAvailable: systemAvailable)
                let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                return offered.indices.contains(index) ? offered[index] : nil
            },
            system: { TtsRecoveryAlert.Choice(candidate: $0, language: mismatch.language) },
            openModels: { _ in openModels(language: mismatch.language) },
            // The existing flow confirms the download, installs it and returns the candidate.
            download: { _ in await TtsLanguageDownload.offer(for: mismatch, isCurrent: isCurrent) })
    }

    /// The alert shown when a book without an installed voice is opened; true opens the voice models.
    static func askToOpenModels(language: String, in window: NSWindow) async -> Bool {
        let alert = makeAlert(language: language, recommended: nil, systemAvailable: false)
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    /// The Models screen, on the book's language, as a sheet over the current window.
    static func openModels(language: String) {
        guard let app = NSApp.delegate as? EpubToMp3App,
              let host = NSApp.keyWindow?.contentViewController else { return }
        let models = MacModelsViewController(settings: app.settings, focusLanguage: language)
        var sheet: NSViewController?
        let container = MacSettingsDetailNavigation(detail: models) { [weak host] in
            if let sheet { host?.dismiss(sheet) }
        }
        sheet = container
        container.preferredContentSize = NSSize(width: 760, height: 620)
        host.presentAsSheet(container)
    }
}
#endif
