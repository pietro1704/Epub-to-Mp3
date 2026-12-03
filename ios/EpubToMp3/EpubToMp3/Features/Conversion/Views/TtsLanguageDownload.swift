#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@MainActor
enum TtsLanguageDownload {
    static func offer(for mismatch: TtsLanguageMismatch, isCurrent: @escaping () -> Bool) async -> TtsRecoveryAlert.Choice? {
        let client = SpeechModelLibraryClient.shared
        do {
            let snapshot = try await client.languageSnapshot(mismatch.language)
            guard !Task.isCancelled, isCurrent() else { return nil }
            let entries = snapshot.entries.filter {
                $0.compatibility.compatible && $0.distribution.installable
                    && $0.identity.provider != "edge" && $0.licence.validation != "rejected"
                    && $0.languageEvidence.routingTags.contains(where: {
                        $0.split(separator: "-").first?.lowercased() == mismatch.language.split(separator: "-").first?.lowercased()
                    })
            }
            guard let entry = entries.first else {
                await confirm(title: L10n.string("tts.recovery.title"),
                    message: L10n.string("tts.recovery.none", BookLanguagePicker.title(mismatch.language)), action: nil)
                return nil
            }
            let details = SpeechModelLibraryViewState(snapshot: snapshot).details(for: entry)
            let accepted = await confirm(title: L10n.string("language.downloadTitle", BookLanguagePicker.title(mismatch.language)),
                message: L10n.string("language.downloadMessage", entry.presentation.modelName) + "\n\n" + details,
                action: L10n.string("settings.modelInstall.confirm"))
            guard accepted, !Task.isCancelled, isCurrent() else { return nil }
            try await installShowingProgress(entry, language: mismatch.language, client: client)
            guard !Task.isCancelled, isCurrent() else { return nil }
            let candidates = try await client.recoveryCandidates(for: mismatch)
            guard let selected = candidates.first else { return nil }
            return .init(candidate: selected, language: mismatch.language)
        } catch {
            guard !Task.isCancelled, isCurrent() else { return nil }
            _ = await confirm(title: L10n.string("tts.recovery.title"),
                message: AppErrorReporter.message(error, context: "Install a language-compatible voice"), action: nil)
            return nil
        }
    }

    /// Installs the model while a cancellable alert shows the bar, speed and time left
    /// that `converter-core` measures. The alert is dismissed when the install ends.
    private static func installShowingProgress(_ entry: SpeechModelSnapshot.Entry, language: String,
                                               client: SpeechModelLibraryClient) async throws {
        let installation = Task {
            try await client.install(modelID: entry.identity.modelID,
                acceptedTermsFingerprint: entry.licence.requiresAcceptance ? entry.licence.termsFingerprint : nil,
                language: language)
        }
        let presenter = DownloadProgressPresenter(modelName: entry.presentation.modelName) { installation.cancel() }
        await presenter.show()
        let watcher = Task {
            for await event in await client.watchInstall(modelID: entry.identity.modelID) {
                presenter.apply(event)
                if event.stage.isFinished { break }
            }
        }
        defer { watcher.cancel() }
        do { _ = try await installation.value } catch { await presenter.dismiss(); throw error }
        await presenter.dismiss()
    }

    @discardableResult
    private static func confirm(title: String, message: String, action: String?) async -> Bool {
        #if os(iOS)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var presenter = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = presenter?.presentedViewController { presenter = presented }
        guard let presenter else { return false }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            if let action {
                alert.addAction(UIAlertAction(title: action, style: .default) { _ in continuation.resume(returning: true) })
            }
            alert.addAction(UIAlertAction(title: L10n.string(action == nil ? "common.ok" : "common.cancel"), style: .cancel) { _ in continuation.resume(returning: false) })
            presenter.present(alert, animated: true)
        }
        #elseif os(macOS)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        if let action { alert.addButton(withTitle: action) }
        alert.addButton(withTitle: L10n.string(action == nil ? "common.ok" : "common.cancel"))
        return alert.runModal() == .alertFirstButtonReturn && action != nil
        #else
        return false
        #endif
    }
}

#if os(iOS)
@MainActor
private final class DownloadProgressPresenter {
    private let progress: TtsMissingVoiceAlert.DownloadProgressAlert
    private weak var presenter: UIViewController?

    init(modelName: String, cancel: @escaping () -> Void) {
        progress = TtsMissingVoiceAlert.DownloadProgressAlert(modelName: modelName)
        progress.alert.addAction(UIAlertAction(title: L10n.string("common.cancel"), style: .cancel) { _ in cancel() })
    }

    func show() async {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        guard let top else { return }
        presenter = top
        await withCheckedContinuation { continuation in
            top.present(progress.alert, animated: true) { continuation.resume() }
        }
    }

    func apply(_ event: SpeechModelInstallEvent) { progress.apply(event) }

    func dismiss() async {
        guard presenter?.presentedViewController === progress.alert else { return }
        await withCheckedContinuation { continuation in
            presenter?.dismiss(animated: false) { continuation.resume() }
        }
    }
}
#elseif os(macOS)
@MainActor
private final class DownloadProgressPresenter {
    private let alert = NSAlert()
    private let bar = NSProgressIndicator()
    private let modelName: String
    private var sheetWindow: NSWindow?

    init(modelName: String, cancel: @escaping () -> Void) {
        self.modelName = modelName
        alert.messageText = L10n.string("tts.missingVoice.downloading")
        alert.addButton(withTitle: L10n.string("common.cancel"))
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        bar.frame = NSRect(x: 0, y: 0, width: 300, height: 16)
        bar.setAccessibilityIdentifier("tts.missingVoice.progressBar")
        alert.accessoryView = bar
        self.cancel = cancel
        apply(nil)
    }

    private var cancel: () -> Void = {}

    func show() async {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        sheetWindow = window
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.cancel() }
        }
    }

    func apply(_ event: SpeechModelInstallEvent?) {
        let value = ModelDownloadProgressPresentation(event: event)
        bar.doubleValue = Double(value.fraction)
        bar.setAccessibilityLabel(value.status)
        alert.informativeText = modelName + "\n" + value.status
    }

    func dismiss() async {
        guard let sheetWindow, sheetWindow.attachedSheet === alert.window else { return }
        cancel = {}
        sheetWindow.endSheet(alert.window)
    }
}
#endif
