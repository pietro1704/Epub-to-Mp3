import Foundation

/// The resume rewind one book uses instead of the app-wide setting, per pause length (RESUME-REWIND-PER-BOOK).
/// A length without a value follows the app-wide setting ("Use default"); converter-core resolves both, so an
/// invalid stored value falls back to the setting there.
struct BookResumeRewindOverrides {
    private static let key = "book.resumeRewindOverrides.v1"
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func seconds(_ length: PlaybackResumeRewind.Length, bookID: String) -> Int? { stored[bookID]?[length.rawValue] }

    /// `nil` returns the book to the app-wide setting for `length`.
    func set(_ seconds: Int?, _ length: PlaybackResumeRewind.Length, bookID: String) {
        var books = stored
        var values = books[bookID] ?? [:]
        values[length.rawValue] = seconds
        books[bookID] = values.isEmpty ? nil : values
        defaults.set(books, forKey: Self.key)
    }

    /// The book was removed from the library.
    func remove(bookID: String) {
        var books = stored
        books[bookID] = nil
        defaults.set(books, forKey: Self.key)
    }

    private var stored: [String: [String: Int]] {
        defaults.dictionary(forKey: Self.key) as? [String: [String: Int]] ?? [:]
    }
}

/// The per-book rewind choices the open book's reader settings offer: "Use default (…)" first, then
/// converter-core's choices for that pause length.
extension AppSettings {
    /// The open book's own choice for `length`, or nil when it uses the default.
    func bookResumeRewindSeconds(_ length: PlaybackResumeRewind.Length) -> Int? {
        bookScopeBookID.flatMap { bookResumeRewinds.seconds(length, bookID: $0) }
    }

    func setBookResumeRewindSeconds(_ seconds: Int?, for length: PlaybackResumeRewind.Length) {
        guard let bookID = bookScopeBookID else { return }
        bookResumeRewinds.set(seconds, length, bookID: bookID)
        objectWillChange.send()
    }

    /// "Use default (2 s)": the app-wide value the book follows without its own choice.
    func bookResumeRewindDefaultLabel(_ length: PlaybackResumeRewind.Length) -> String {
        L10n.string("readerSettings.resumeRewindDefault", PlaybackResumeRewind.label(seconds: resumeRewindSeconds(length)))
    }

    /// What the open book's row shows: its own choice, or the default it follows.
    func bookResumeRewindLabel(_ length: PlaybackResumeRewind.Length) -> String {
        bookResumeRewindSeconds(length).map(PlaybackResumeRewind.label(seconds:)) ?? bookResumeRewindDefaultLabel(length)
    }

    /// The choices, with `nil` for "Use default"; empty when converter-core is unavailable.
    func bookResumeRewindOptions(_ length: PlaybackResumeRewind.Length) -> [(String, Int?)] {
        let choices = PlaybackResumeRewind.embedded.choices(length)
        guard !choices.isEmpty else { return [] }
        return [(bookResumeRewindDefaultLabel(length), nil)]
            + choices.map { (PlaybackResumeRewind.label(seconds: $0), Optional($0)) }
    }
}
