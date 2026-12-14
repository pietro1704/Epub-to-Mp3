#if os(iOS)
import Combine
import UIKit

extension MainReaderScreenController {
    // The reader is the only iOS entry point for starting/resuming playback
    // (Book Detail no longer sits between the library grid and the reader).
    @objc
    func listenTapped() {
        startListening(presentsFullPlayer: true)
    }

    /// The compact player's play button starts local conversion for a newly
    /// opened book. It deliberately keeps the reader visible; tapping the
    /// mini player's content remains the explicit route to the full player.
    func startListeningFromMiniPlayer() {
        startListening(presentsFullPlayer: false)
    }

    func dismissListeningSession() {
        listeningRecovery.invalidate()
        listeningSession.cancel()
        player.pause()
        player.persistResumePoint(force: true)
        player.stop()
        player.clearConversionState()
    }

    func reportListeningFailure(_ error: Error) {
        listeningRecovery.report(error, bookID: currentBook?.id,
            isVisible: { [weak self] in self?.viewIfLoaded?.window != nil },
            currentBookID: { [weak self] in self?.currentBook?.id }) { error in
                ReaderListeningAlerts.present(error, from: self, library: { [weak self] in self?.library })
            }
    }

    func voicePickerRequest(bookID: String) -> ReaderVoicePickerRequest {
        ReaderVoicePickerRequest(settings: settings, library: library, player: player,
            currentContext: { [weak self] in
                guard let self, let book = currentBook, book.id == bookID else { return nil }
                return listeningSession.voicePickerContext(for: book)
            }) { [weak self] target, options in
                self?.startListening(presentsFullPlayer: false, requestedChapter: target.chapter,
                    optionsOverride: options, voiceChange: target)
            }
    }

    /// Restarts the upcoming audio when a narration setting changes while listening.
    func followNarrationSettings() {
        narrationFollower = NarrationSettingsFollower(settings: settings) { [weak self] in
            guard let self, let bookID = listeningSession.listeningBookID else { return }
            await voicePickerRequest(bookID: bookID).applyChangedSettings()
        }
    }

    func presentVoiceModels(bookID: String) {
        let request = voicePickerRequest(bookID: bookID)
        ReaderVoicePickerPresentation.present(from: self, anchor: readerNavigation.readerNavigationItem.rightBarButtonItems?.first,
            request: request)
    }

    func presentPunctuation(bookID: String) {
        ReaderPunctuationPresentation.present(from: self,
            anchor: readerNavigation.readerNavigationItem.rightBarButtonItems?.first,
            request: voicePickerRequest(bookID: bookID))
    }

    /// Opening a book no installed voice can read offers the voice models.
    func warnMissingVoice(for book: BookEntity) {
        Task { [weak self] in
            guard let self else { return }
            await LanguageModelPlayback.warnMissingVoiceOnOpen(
                for: book, settings: settings, dependencies: .live(library: library),
                ask: { [weak self] language in
                    guard let self, currentBook?.id == book.id, view.window != nil,
                          presentedViewController == nil else { return false }
                    return await TtsMissingVoiceAlert.askToOpenModels(language: language, on: self)
                },
                openModels: { [weak self] language in
                    Task { [weak self] in
                        guard let self else { return }
                        await TtsMissingVoiceAlert.openSettings(language: language, snapshot: nil, from: self, client: .shared)
                    }
                })
        }
    }

    func resolveLanguageModelThenStart(book: BookEntity, presentsFullPlayer: Bool, requestedChapter: Int?,
                                               requestedRatio: Double?, voiceChange: ReaderVoiceChange?,
                                               pdfAnchor: PDFReadingAudioMap.Anchor?, textAnchor: String?) {
        languageResolutionTask?.cancel()
        languageResolutionTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await LanguageModelPlayback.outcome(
                for: book, settings: settings, hasExplicitSelection: false, dependencies: .live(library: library))
            let isCurrent = { [weak self] in self?.currentBook?.id == book.id && !Task.isCancelled }
            guard isCurrent() else { return }
            if case .missing = outcome {} else {
                // BOOK-LANGUAGE-PROFILE: warn about the profile's languages without a voice, before playing, never blocking.
                let dependencies = LanguageModelPlayback.Dependencies.live(library: library)
                Task { @MainActor [settings] in
                    PlatformFallbackNotice.showMissingProfileLanguages(
                        await LanguageModelPlayback.missingProfileLanguages(for: book, settings: settings, dependencies: dependencies))
                }
            }
            @MainActor func begin(options: ConversionOptions? = nil, recovery: TtsRecoveryAlert.Choice? = nil) {
                startListening(presentsFullPlayer: presentsFullPlayer, requestedChapter: requestedChapter,
                               requestedRatio: requestedRatio, recovery: recovery, optionsOverride: options,
                               voiceChange: voiceChange, pdfAnchor: pdfAnchor, textAnchor: textAnchor,
                               languageResolved: true)
            }
            switch outcome {
            case .useSettings: begin()
            case let .use(preferences): begin(options: NarrationConversionOptions.current(for: preferences))
            case let .missing(language):
                // Never downloads on its own: the recovery alert asks (download, system voice, Models).
                let error = LanguageModelPlayback.missingModelError(language: language)
                if let choice = await TtsRecoveryAlert.choose(for: error, isCurrent: isCurrent), isCurrent() {
                    begin(recovery: choice)
                }
            }
        }
    }

    func startListening(presentsFullPlayer: Bool, requestedChapter: Int? = nil, requestedRatio: Double? = nil, recovery: TtsRecoveryAlert.Choice? = nil,
                                optionsOverride: ConversionOptions? = nil, voiceChange: ReaderVoiceChange? = nil,
                                pdfAnchor: PDFReadingAudioMap.Anchor? = nil, textAnchor: String? = nil, languageResolved: Bool = false) {
        guard let book = currentBook, book.fileType.supportsAudioConversion else { return }
        guard !isLoadingBookContent else { return }
        guard readerController == nil || readerBookID == book.id else { return }
        MiniPlayerDismissal(defaults: sessionDefaults).allowPlayback(bookID: book.id)
        let priority = requestedChapter ?? readerController?.currentReaderChapterIndex
            ?? ReaderPlaybackPriorityChapter.index(bookID: book.id, location: location, progressDefaults: sessionDefaults)
        let pageRatio = ReaderListeningStartLocation.pageRatio(bookID: book.id, chapter: priority,
            explicitRatio: requestedRatio, voiceChange: voiceChange, pdfAnchor: pdfAnchor, location: location)
        // The book's language is resolved first (analysis off the main thread, cached per book), unless
        // the listener made an explicit per-job selection or this is the retry after a recovery. The Play
        // intent (chapter and page) is captured now, not after the asynchronous resolution.
        if optionsOverride == nil, recovery == nil, !languageResolved {
            resolveLanguageModelThenStart(book: book, presentsFullPlayer: presentsFullPlayer, requestedChapter: priority,
                requestedRatio: pageRatio, voiceChange: voiceChange, pdfAnchor: pdfAnchor, textAnchor: textAnchor)
            return
        }
        let catalog = readerController?.playbackChapterCatalog
            ?? LocalFulltextCache.inMemoryPayload(bookId: book.id)?.chapters.map {
                (index: $0.zeroBasedEpubIndex, title: $0.displayTitle)
            } ?? []
        listeningRecovery.begin { [weak self] choice in
            guard let self, currentBook?.id == book.id else { return }
            startListening(presentsFullPlayer: presentsFullPlayer, requestedChapter: priority, requestedRatio: pageRatio,
                recovery: choice, optionsOverride: optionsOverride, voiceChange: voiceChange, pdfAnchor: pdfAnchor,
                textAnchor: textAnchor)
        }
        var options = optionsOverride ?? NarrationConversionOptions.current(for: settings.ttsPreferences)
        if let recovery { options = options.recovering(with: recovery.candidate, language: recovery.language) }
        listeningSession.start(book: book, priority: priority, pageRatio: pageRatio,
                               catalog: catalog, conversionOptions: options,
                               presentsFullPlayer: presentsFullPlayer,
                               chapterEstimates: readerController?.playbackChapterEstimates
                                   ?? ChapterPlaybackTimeline.estimates(for:
                                       LocalFulltextCache.inMemoryPayload(bookId: book.id)?.chapters ?? []),
                               voiceChange: voiceChange, pdfAnchor: pdfAnchor, textAnchor: textAnchor)
    }
}
#endif
