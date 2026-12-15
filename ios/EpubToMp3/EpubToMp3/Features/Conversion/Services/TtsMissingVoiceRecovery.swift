import Foundation

/// How a listener leaves "no installed voice reads this language", shared by every Apple client:
/// load the catalogue and the installed voices, ask, then dispatch. The native alert, the Models
/// screen and the download confirmation belong to each platform.
@MainActor
enum TtsMissingVoiceRecovery {
    enum Action: Equatable { case recommended, models, system, cancel }

    struct Offer {
        let snapshot: SpeechModelSnapshot?
        let recommended: SpeechModelSnapshot.Entry?
        let systemVoice: InstalledSpeechVoicePolicy.Voice?
    }

    static func choose<Choice>(
        language: String,
        snapshot: () async -> SpeechModelSnapshot?,
        voices: () -> [InstalledSpeechVoicePolicy.Voice] = TtsMissingVoicePreflight.installedSystemVoices,
        isCurrent: () -> Bool,
        ask: (Offer) async -> Action?,
        system: (TtsRecoveryCandidate) -> Choice,
        openModels: (Offer) async -> Void,
        download: (Offer) async -> Choice?
    ) async -> Choice? {
        let loaded = await snapshot()
        guard !Task.isCancelled, isCurrent() else { return nil }
        let installed = voices()
        let selected = InstalledSpeechVoicePolicy.select(language: language, voices: installed)
        let offer = Offer(snapshot: loaded, recommended: loaded.flatMap { TtsMissingVoicePolicy.recommended(in: $0) },
                          systemVoice: installed.first { $0.identifier == selected })
        let action = await ask(offer)
        guard !Task.isCancelled, isCurrent() else { return nil }
        switch action {
        case .cancel, nil: return nil
        case .system:
            return offer.systemVoice.map { system(TtsRecoveryCandidate(name: $0.name, selection: .systemDefault)) }
        case .models:
            await openModels(offer)
            return nil
        case .recommended:
            return await download(offer)
        }
    }
}
