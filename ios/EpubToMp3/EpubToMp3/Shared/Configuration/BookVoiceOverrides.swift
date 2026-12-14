import Foundation

/// The voice the listener picked for one book in the reader. Rust decides whether it can still be used
/// (`book_voice`); the global and per-language choices are never changed by it.
struct BookVoiceOverrides {
    private static let key = "book.voiceOverrides.v1"
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func voice(bookID: String) -> TtsSelection? { stored[bookID] }

    func set(_ voice: TtsSelection?, bookID: String) {
        var voices = stored
        voices[bookID] = voice
        do { defaults.set(try JSONEncoder().encode(voices), forKey: Self.key) }
        catch { _ = AppErrorReporter.message(error, context: "Save the book voice") }
    }

    private var stored: [String: TtsSelection] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: TtsSelection].self, from: $0) } ?? [:]
    }
}

/// One book's own punctuation narration, over the general setting (Rust `PunctuationNarrationOverride`):
/// a group the listener never touched keeps the general one.
struct BookPunctuationOverride: Codable, Equatable {
    var quotes: Bool?
    var parentheses: Bool?
    var dashes: Bool?
    var colons: Bool?
}

struct BookPunctuation {
    private static let key = "book.punctuationNarration.v1"
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func narration(bookID: String, general: PunctuationNarration?) -> PunctuationNarration {
        let book = stored[bookID]
        let base = general ?? PunctuationNarration()
        return PunctuationNarration(quotes: book?.quotes ?? base.quotes,
                                    parentheses: book?.parentheses ?? base.parentheses,
                                    dashes: book?.dashes ?? base.dashes,
                                    colons: book?.colons ?? base.colons)
    }

    func set(_ group: WritableKeyPath<BookPunctuationOverride, Bool?>, _ narrated: Bool, bookID: String) {
        var books = stored
        var book = books[bookID] ?? BookPunctuationOverride()
        book[keyPath: group] = narrated
        books[bookID] = book
        do { defaults.set(try JSONEncoder().encode(books), forKey: Self.key) }
        catch { _ = AppErrorReporter.message(error, context: "Save the book punctuation narration") }
    }

    /// Puts the book's choices into the options conversion receives.
    func applying(to options: ConversionOptions, bookID: String) -> ConversionOptions {
        guard stored[bookID] != nil else { return options }
        var options = options
        // A job may carry only its engine and voice; the book's choice still has to reach Rust.
        // Online fallback stays at the user's stored consent.
        var preferences = options.ttsPreferences ?? TtsPreferences(
            primary: TtsSelection(engine: options.engine ?? "piper", modelID: options.modelID, voice: options.voice),
            secondary: nil,
            allowOnlineFallback: defaults.bool(forKey: SpeechPreferenceMigration.Key.onlineFallbackConsent))
        preferences.punctuationNarration = narration(bookID: bookID, general: preferences.punctuationNarration).sentValue
        options.ttsPreferences = preferences
        return options
    }

    private var stored: [String: BookPunctuationOverride] {
        defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: BookPunctuationOverride].self, from: $0) } ?? [:]
    }
}
