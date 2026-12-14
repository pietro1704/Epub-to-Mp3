import Foundation
import OSLog

/// Applies the user's per-language model choice when a listening request starts.
///
/// Rust owns the decision (`converter_tts_resolve_language_model_json_v1`); this
/// type only gathers its inputs and turns the answer into the request's voices.
/// It never downloads anything: a missing model is reported so the caller can ask.
///
/// Rules (SETTINGS-MODELS-BY-LANGUAGE / PLAYBACK-USES-LANGUAGE-MODEL):
/// - an explicit per-job selection is authoritative and skips the resolver;
/// - otherwise the resolver always runs: the voice picked for this book, else the language's stored choice, else the saved primary when
///   it can read the book's language (pt with Faber = exactly today's result), else the best
///   installed local model of the language, else the system voice (if allowed), else a missing model;
/// - an unconfirmed language keeps the current confirmation flow;
/// - the language is analyzed off the main thread and cached per book.
@MainActor
enum LanguageModelPlayback {
    nonisolated static let log = Logger(subsystem: "epub2mp3", category: "Conversion")

    enum Outcome: Equatable {
        /// Use the saved preferences exactly as today.
        case useSettings
        /// The saved preferences with the language's resolved narration as primary.
        case use(TtsPreferences)
        /// No usable model for the book's language: ask, never download on its own.
        case missing(language: String)
    }

    struct Dependencies {
        var bookLanguage: (BookEntity) async -> String?
        var resolve: (LanguageModelResolutionRequest) throws -> LanguageModelResolution
        var installedModelIDs: () async -> [String]
        var systemVoiceLanguages: () -> [String]
        /// The languages of the book's profile (after `bookLanguage` analyzed it); empty when unknown.
        var profileLanguages: (BookEntity) async -> [String] = { _ in [] }
        /// The book's language analysis, when the caller has one (`bookLanguage` stays for callers that only know a tag).
        var bookAnalysis: (BookEntity) async -> BookLanguageAnalysis? = { _ in nil }
        /// The language the user set for the whole book (BookLanguageCorrections); wins over every analysis.
        var userLanguage: (BookEntity) -> String? = { _ in nil }
        /// The voices of the book's other languages, as Rust's narration plan answers them.
        var languageVoices: (LanguageModelResolutionRequest, BookLanguageAnalysis, _ correction: String?) -> [String: TtsSelection]
            = { LanguageModelPlayback.planLanguageVoices($0, analysis: $1, correction: $2) }
        /// Why a book is not read by a Piper model: one line with the language and Rust's reasons, no book data.
        var record: (String) -> Void = { LanguageModelPlayback.log.notice("\($0, privacy: .public)") }

        @MainActor
        static func live(library: LibraryStore) -> Self {
            Self(
                bookLanguage: { await ReaderModelSwitch.bookLanguage(of: $0, library: library) },
                resolve: { try ConverterFFIAdapter.shared.resolveLanguageModel($0) },
                installedModelIDs: {
                    guard let snapshot = try? await SpeechModelLibraryClient.shared.snapshot(probeRuntime: false) else { return [] }
                    return snapshot.entries.filter { $0.installation.state == .installed }.map(\.identity.modelID)
                },
                systemVoiceLanguages: { Array(ModelsByLanguageModel.installedSystemVoiceLanguages()) },
                profileLanguages: { ReaderModelSwitch.profileLanguages(of: $0) },
                bookAnalysis: { await ReaderModelSwitch.analysis(of: $0, library: library) },
                userLanguage: { ReaderModelSwitch.correctedLanguage(of: $0) })
        }
    }

    static func outcome(
        for book: BookEntity, settings: AppSettings, hasExplicitSelection: Bool, dependencies: Dependencies
    ) async -> Outcome {
        guard !hasExplicitSelection else { return .useSettings }
        let bookVoice = settings.bookVoices.voice(bookID: book.id)
        // Without a language or a resolver answer, the book's own voice still applies.
        let unresolved = bookVoice.map { use($0, settings: settings) } ?? .useSettings
        guard let language = await resolvedLanguage(of: book, dependencies) else { return unresolved }
        var request = LanguageModelResolutionRequest(bookLanguage: language, platform: LanguageModelResolutionRequest.currentPlatform)
        request.bookVoice = bookVoice
        request.perLanguageChoices = settings.languageModelChoices
        request.primary = settings.primaryTtsSelection
        request.allowOnlineFallback = settings.allowOnlineAudioFallback
        request.allowAutomaticSystemVoiceFallback = settings.allowAutomaticSystemVoiceFallback
        request.installedModelIDs = await dependencies.installedModelIDs()
        request.systemVoices = dependencies.systemVoiceLanguages()
        // A resolver failure falls back to today's behavior rather than blocking playback.
        guard let resolution = try? dependencies.resolve(request) else { return unresolved }
        if resolution.status != .selected {
            dependencies.record("No Piper voice for \(language): \(resolution.status.rawValue) "
                                + "(\(resolution.reasons.joined(separator: ", ")))")
        }
        switch resolution.status {
        case .missingModel:
            return .missing(language: language)
        case .selected, .systemFallback:
            guard let selection = resolution.selection else { return .useSettings }
            var voices: [String: TtsSelection] = [:]
            if let analysis = await dependencies.bookAnalysis(book) {
                voices = dependencies.languageVoices(request, analysis, dependencies.userLanguage(book))
            }
            return use(selection, languageVoices: voices, settings: settings)
        }
    }

    nonisolated static func planLanguageVoices(
        _ request: LanguageModelResolutionRequest, analysis: BookLanguageAnalysis, correction: String?
    ) -> [String: TtsSelection] {
        guard let json = analysis.raw else { return [:] }
        var inputs = NarrationPlanInputs(voices: request)
        inputs.userCorrection = correction
        inputs.bookVoice = request.bookVoice
        return (try? ConverterFFIAdapter.shared.narrationPlan(bookLanguageJSON: json, inputs: inputs))?.languageVoices ?? [:]
    }

    /// What is missing when a book is opened and no installed voice can read it.
    static func missingVoice(
        for book: BookEntity, settings: AppSettings, dependencies: Dependencies
    ) async -> LanguageModelResolution.Missing? {
        guard settings.bookVoices.voice(bookID: book.id) == nil,
              let language = await resolvedLanguage(of: book, dependencies) else { return nil }
        var request = LanguageModelResolutionRequest(bookLanguage: language, platform: LanguageModelResolutionRequest.currentPlatform)
        request.perLanguageChoices = settings.languageModelChoices
        request.primary = settings.primaryTtsSelection
        request.allowOnlineFallback = settings.allowOnlineAudioFallback
        request.allowAutomaticSystemVoiceFallback = settings.allowAutomaticSystemVoiceFallback
        request.installedModelIDs = await dependencies.installedModelIDs()
        request.systemVoices = dependencies.systemVoiceLanguages()
        guard let resolution = try? dependencies.resolve(request), resolution.status == .missingModel else { return nil }
        return resolution.missing
    }

    /// Opening a book with no installed voice asks once; accepting preselects Rust's ideal voice and opens Models.
    static func warnMissingVoiceOnOpen(
        for book: BookEntity, settings: AppSettings, dependencies: Dependencies,
        ask: (_ language: String) async -> Bool, openModels: (_ language: String) -> Void
    ) async {
        guard let missing = await missingVoice(for: book, settings: settings, dependencies: dependencies),
              await ask(missing.language) else { return }
        // An uninstalled choice is skipped by Rust until the user installs it from the Models screen.
        if let ideal = missing.ideal {
            settings.selectLanguageModel(TtsSelection(engine: ideal.engine, modelID: ideal.modelID, voice: nil),
                                         for: missing.language)
        }
        openModels(missing.language)
    }

    /// The saved preferences with `selection` as the primary and the voices of the book's other languages.
    private static func use(
        _ selection: TtsSelection, languageVoices: [String: TtsSelection] = [:], settings: AppSettings
    ) -> Outcome {
        let current = settings.ttsPreferences
        // An online voice never comes back without the consent.
        let allowed = { (voice: TtsSelection) in !voice.isEdge || current.allowOnlineFallback }
        let others = languageVoices.filter { allowed($0.value) }
        let primary = allowed(selection) ? selection : current.primary
        guard primary != current.primary || !others.isEmpty else { return .useSettings }
        var preferences = current
        preferences.primary = primary
        preferences.languageVoices = others.isEmpty ? nil : others
        // The reserve must still differ from the primary and respect the online consent.
        if let secondary = preferences.secondary,
           !secondary.canBeSecondary(to: primary, allowOnlineFallback: preferences.allowOnlineFallback) {
            preferences.secondary = nil
        }
        return .use(preferences)
    }

    /// The language the model is resolved for: the user's correction, else the analysis' primary language
    /// (`BookLanguageAnalysis.resolvedLanguage`). A caller that only knows a tag keeps using `bookLanguage`.
    static func resolvedLanguage(of book: BookEntity, _ dependencies: Dependencies) async -> String? {
        let correction = dependencies.userLanguage(book)
        if let analysis = await dependencies.bookAnalysis(book) {
            return analysis.resolvedLanguage(userCorrection: correction)
        }
        if let correction, !correction.isEmpty { return correction }
        return await dependencies.bookLanguage(book)
    }

    /// Languages of the book's profile, other than its main one, that have no usable voice. A warning before playing,
    /// never a block: the main voice reads those passages and installing a model stays an explicit action.
    static func missingProfileLanguages(
        for book: BookEntity, settings: AppSettings, dependencies: Dependencies
    ) async -> [String] {
        guard let main = await resolvedLanguage(of: book, dependencies) else { return [] }
        let mainKey = SpeechPreferences.languageKey(main)
        var seen: Set<String> = [mainKey]
        var missing: [String] = []
        let installed = await dependencies.installedModelIDs()
        for language in await dependencies.profileLanguages(book) {
            let key = SpeechPreferences.languageKey(language)
            guard seen.insert(key).inserted else { continue }
            var request = LanguageModelResolutionRequest(bookLanguage: language, platform: LanguageModelResolutionRequest.currentPlatform)
            request.perLanguageChoices = settings.languageModelChoices
            request.primary = settings.primaryTtsSelection
            request.allowOnlineFallback = settings.allowOnlineAudioFallback
            request.allowAutomaticSystemVoiceFallback = settings.allowAutomaticSystemVoiceFallback
            request.installedModelIDs = installed
            request.systemVoices = dependencies.systemVoiceLanguages()
            // A resolver failure never blocks or warns.
            guard let resolution = try? dependencies.resolve(request), resolution.status == .missingModel else { continue }
            missing.append(key)
        }
        return missing
    }

    /// Options for a background conversion of a book (offline chapters): the language's resolved
    /// narration like a listening request, and the missing-model error the shared recovery messages
    /// understand when nothing can read the language.
    static func conversionOptions(
        for book: BookEntity, settings: AppSettings, dependencies: Dependencies
    ) async throws -> ConversionOptions {
        switch await outcome(for: book, settings: settings, hasExplicitSelection: false, dependencies: dependencies) {
        case .useSettings: return NarrationConversionOptions.current(for: settings.ttsPreferences)
        case let .use(preferences): return NarrationConversionOptions.current(for: preferences)
        case let .missing(language): throw missingModelError(language: language)
        }
    }

    /// The same mismatch the conversion reports, so the existing recovery alert (download the
    /// recommended model, use the system voice, open Models) handles it on every platform.
    static func missingModelError(language: String) -> Error {
        let context = (try? JSONSerialization.data(withJSONObject: ["language": language, "model_id": "piper"],
                                                   options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return EmbeddedConverterError.conversionFailed(
            "No installed voice for book language [[tts_language_mismatch_v1]]" + context + "[[/tts_language_mismatch_v1]]")
    }
}
