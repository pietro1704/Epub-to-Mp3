import Foundation

/// What a reader Play needs before it reaches `ReaderListeningSession`, shared by the Mac and iOS readers.
@MainActor
enum ReaderListeningStart {
    /// The chapters listed while the audio is being prepared, from the open book's cached text.
    static func catalog(bookID: String) -> [(index: Int, title: String)] {
        LocalFulltextCache.inMemoryPayload(bookId: bookID)?.chapters.map {
            (index: $0.zeroBasedEpubIndex, title: $0.displayTitle)
        } ?? []
    }

    static func chapterEstimates(bookID: String) -> [Int: TimeInterval] {
        ChapterPlaybackTimeline.estimates(for: LocalFulltextCache.inMemoryPayload(bookId: bookID)?.chapters ?? [])
    }

    /// The narration options for the book's language. Nil when the request is no longer wanted, or the
    /// listener declined to replace a missing voice.
    static func options(for book: BookEntity, settings: AppSettings, library: LibraryStore,
                        isCurrent: @escaping @MainActor () -> Bool) async -> ConversionOptions? {
        let outcome = await LanguageModelPlayback.outcome(
            for: book, settings: settings, hasExplicitSelection: false, dependencies: .live(library: library))
        guard isCurrent() else { return nil }
        if case .missing = outcome {} else {
            // BOOK-LANGUAGE-PROFILE: warn about the profile's languages without a voice, before playing, never blocking.
            let dependencies = LanguageModelPlayback.Dependencies.live(library: library)
            Task { @MainActor in
                PlatformFallbackNotice.showMissingProfileLanguages(
                    await LanguageModelPlayback.missingProfileLanguages(for: book, settings: settings, dependencies: dependencies))
            }
        }
        switch outcome {
        case .useSettings: return NarrationConversionOptions.current(for: settings.ttsPreferences)
        case let .use(preferences): return NarrationConversionOptions.current(for: preferences)
        case let .missing(language):
            // Never downloads on its own: the recovery alert asks (download, system voice, Models).
            let saved = NarrationConversionOptions.current(for: settings.ttsPreferences)
            let error = LanguageModelPlayback.missingModelError(language: language)
            guard let choice = await TtsRecoveryAlert.choose(for: error, isCurrent: isCurrent), isCurrent() else { return nil }
            return saved.recovering(with: choice.candidate, language: choice.language)
        }
    }
}
