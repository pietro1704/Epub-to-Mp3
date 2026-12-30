import Foundation

struct WidgetBook: Codable {
    let id: String
    var title: String
    var author: String?
    var lastOpenedAt: Date?
    var lastChapterIndex: Int?
    var coverPNG: Data?

    enum CodingKeys: String, CodingKey {
        case id, title, author, lastOpenedAt, lastChapterIndex, coverPNG
    }

    /// The cover picked in the app, and the one drawn for books without their own.
    private enum OtherCoverKeys: String, CodingKey { case chosenCover, generatedCoverPNG }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id             = try c.decode(String.self, forKey: .id)
        title          = try c.decode(String.self, forKey: .title)
        author         = try c.decodeIfPresent(String.self, forKey: .author)
        lastOpenedAt   = try c.decodeIfPresent(Date.self, forKey: .lastOpenedAt)
        lastChapterIndex = try c.decodeIfPresent(Int.self, forKey: .lastChapterIndex)
        let other      = try decoder.container(keyedBy: OtherCoverKeys.self)
        coverPNG       = try other.decodeIfPresent(Data.self, forKey: .chosenCover)
            ?? c.decodeIfPresent(Data.self, forKey: .coverPNG)
            ?? other.decodeIfPresent(Data.self, forKey: .generatedCoverPNG)
    }
}

enum WidgetSharedLibrary {
    static let appGroupID = "group.com.pietrocode.epubtomp3"
    static let libraryKey = "library.books.v1"
    static let nowPlayingKey = "currentlyPlayingBookId"
    static let nowPlayingChapterNameKey = "widget.nowPlayingChapterName"
    static let nowPlayingAuthorKey = "widget.nowPlayingAuthor"
    static let nowPlayingProgressKey = "widget.nowPlayingProgress"
    static let nowPlayingIsPlayingKey = "widget.nowPlayingIsPlaying"
    static let nowPlayingChapterRemainingKey = "widget.nowPlayingChapterRemainingSeconds"
    static let nowPlayingBookRemainingKey = "widget.nowPlayingBookRemainingSeconds"
    static let nowPlayingTotalChaptersKey = "widget.nowPlayingTotalChapters"

    static func defaults() -> UserDefaults? { UserDefaults(suiteName: appGroupID) }

    static func loadBooks(defaults: UserDefaults?) -> [WidgetBook] {
        guard
            let defaults,
            let data = defaults.data(forKey: libraryKey),
            let books = try? JSONDecoder().decode([WidgetBook].self, from: data)
        else { return [] }
        return books
    }

}
