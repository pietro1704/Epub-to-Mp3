import Combine
import Foundation

/// Calls `apply` after a narration setting (voice, per-language voice, silence trim, punctuation, footnotes,
/// fallback) changes, wherever in the app it was changed.
@MainActor
final class NarrationSettingsFollower {
    private struct Narration: Equatable {
        let preferences: TtsPreferences
        let languageChoices: [String: TtsSelection]
    }

    private var observation: AnyCancellable?

    init(settings: AppSettings, apply: @escaping @MainActor () async -> Void) {
        let narration = { @MainActor in
            Narration(preferences: settings.ttsPreferences, languageChoices: settings.languageModelChoices)
        }
        var last = narration()
        observation = settings.speechPreferences.objectWillChange
            // `objectWillChange` fires before the value is stored.
            .receive(on: DispatchQueue.main)
            .sink { _ in
                MainActor.assumeIsolated {
                    let current = narration()
                    guard current != last else { return }
                    last = current
                    Task { await apply() }
                }
            }
    }
}
