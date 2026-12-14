import Foundation

/// Shared reader command behind the native voice selectors.
@MainActor
struct ReaderVoicePickerRequest {
    struct Context {
        let book: BookEntity
        var jobID: String? = nil
        var requestedVoice: TtsSelection? = nil
        var startingPosition: ReaderVoiceChange? = nil
        var pdfPosition: (chapter: Int, offset: Int)? = nil
        /// What the running listening job synthesizes with; `nil` when the app is not listening to the book.
        var runningPreferences: TtsPreferences? = nil
    }

    let settings: AppSettings
    let library: LibraryStore
    let player: AudioPlayer
    let currentContext: () -> Context?
    let restart: (ReaderVoiceChange, ConversionOptions) -> Void
    /// Resolves the language's voice when the book stops using its own; the live dependencies by default.
    var dependencies: LanguageModelPlayback.Dependencies? = nil

    /// Settings changed while listening: the audio still to come is synthesized again with them, from the current
    /// position. Changes that leave the book's narration as it is (another book voice, speed) do nothing.
    func applyChangedSettings() async {
        guard let context = currentContext(), let running = context.runningPreferences else { return }
        // A book with no usable voice keeps playing as it is; the next Play asks for one.
        guard var options = try? await LanguageModelPlayback.conversionOptions(
            for: context.book, settings: settings, dependencies: dependencies ?? .live(library: library)),
              let current = currentContext(), current.book.id == context.book.id,
              current.runningPreferences == running, options.ttsPreferences != running,
              let target = ReaderVoiceChange.capture(player: player, book: current.book,
                  starting: current.startingPosition, ownedJobID: current.jobID, pdfPosition: current.pdfPosition)
        else { return }
        options.forceReprocess = true
        restart(target, options)
    }

    /// The punctuation groups of the open book, as the reader menu marks them.
    func punctuationChoices() -> [PunctuationChoice] {
        guard let bookID = currentContext()?.book.id else { return [] }
        let narration = settings.bookPunctuation.narration(bookID: bookID,
                                                           general: settings.ttsPreferences.punctuationNarration)
        return PunctuationChoice.Group.allCases.map {
            PunctuationChoice(group: $0, isOn: narration[keyPath: $0.narrated])
        }
    }

    /// Saves the flipped group for this book only; audio still to come is synthesized again with it.
    func toggle(_ choice: PunctuationChoice) async {
        guard let context = currentContext() else { return }
        settings.bookPunctuation.set(choice.group.stored, !choice.isOn, bookID: context.book.id)
        // Loaded audio counts even when paused with no job: it was synthesized without this choice.
        guard var options = try? await LanguageModelPlayback.conversionOptions(
                for: context.book, settings: settings, dependencies: dependencies ?? .live(library: library)),
              let current = currentContext(), current.book.id == context.book.id,
              let target = ReaderVoiceChange.capture(player: player, book: current.book,
                  starting: current.startingPosition, ownedJobID: current.jobID, pdfPosition: current.pdfPosition)
        else { return }
        options.forceReprocess = true
        restart(target, options)
    }

    func picker() -> ReaderVoicePicker? {
        guard let context = currentContext() else { return nil }
        let bookID = context.book.id
        let bookVoice = settings.bookVoices.voice(bookID: bookID)
        let selection = ReaderVoiceChange.selection(player: player, book: context.book,
            ownedJobID: context.jobID, requested: context.requestedVoice,
            configured: bookVoice ?? settings.primaryTtsSelection)
        let title = ReaderVoiceChange.activeVoiceTitle(player: player, book: context.book, ownedJobID: context.jobID)
        let capture: @MainActor (Context) -> ReaderVoiceChange? = { current in
            ReaderVoiceChange.capture(player: player, book: current.book, starting: current.startingPosition,
                ownedJobID: current.jobID, pdfPosition: current.pdfPosition)
        }
        var picker = ReaderVoicePicker(selection: selection, resolvedTitle: title) { choice in
            guard let current = currentContext(), current.book.id == bookID else { return }
            let target = capture(current)
            settings.bookVoices.set(choice, bookID: bookID)
            guard let target else { return }
            var preferences = settings.ttsPreferences
            preferences.primary = choice
            if let secondary = preferences.secondary,
               !secondary.canBeSecondary(to: choice, allowOnlineFallback: preferences.allowOnlineFallback) {
                preferences.secondary = nil
            }
            var options = NarrationConversionOptions.current(for: preferences)
            options.forceReprocess = true
            restart(target, options)
        }
        picker.followsLanguageDefault = bookVoice == nil && context.requestedVoice == nil
            && !ReaderVoiceChange.isPlaying(player: player, book: context.book, ownedJobID: context.jobID)
        guard bookVoice != nil else { return picker }
        picker.useDefault = {
            guard let current = currentContext(), current.book.id == bookID else { return }
            let target = capture(current)
            settings.bookVoices.set(nil, bookID: bookID)
            guard let target else { return }
            let resolved = try? await LanguageModelPlayback.conversionOptions(
                for: current.book, settings: settings, dependencies: dependencies ?? .live(library: library))
            // The listener may have left the book or picked another voice while the language was resolved.
            guard currentContext()?.book.id == bookID, settings.bookVoices.voice(bookID: bookID) == nil else { return }
            var options = resolved ?? NarrationConversionOptions.current(for: settings.ttsPreferences)
            options.forceReprocess = true
            restart(target, options)
        }
        return picker
    }
}

struct PunctuationChoice: Equatable {
    enum Group: CaseIterable {
        case quotes, parentheses, dashes, colons

        var title: String {
            switch self {
            case .quotes: return L10n.string("settings.narrateQuotes")
            case .parentheses: return L10n.string("settings.narrateParentheses")
            case .dashes: return L10n.string("settings.narrateDashes")
            case .colons: return L10n.string("settings.narrateColons")
            }
        }
        var narrated: KeyPath<PunctuationNarration, Bool> {
            switch self {
            case .quotes: return \.quotes
            case .parentheses: return \.parentheses
            case .dashes: return \.dashes
            case .colons: return \.colons
            }
        }
        var stored: WritableKeyPath<BookPunctuationOverride, Bool?> {
            switch self {
            case .quotes: return \.quotes
            case .parentheses: return \.parentheses
            case .dashes: return \.dashes
            case .colons: return \.colons
            }
        }
    }
    let group: Group
    let isOn: Bool
}
