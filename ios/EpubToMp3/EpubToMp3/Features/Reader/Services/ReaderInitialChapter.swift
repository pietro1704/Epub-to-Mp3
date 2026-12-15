import Foundation

/// The chapter a reader opens, one path for iPhone, iPad and Mac. converter-core owns the rule
/// (`reading_position::opening_target`): the saved place wins, then the chapter already held,
/// then the first substantive chapter.
enum ReaderInitialChapter {
    typealias Call = (Data) throws -> Data

    static let embeddedCall: Call = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.readingPositionOpeningTargetJSON(request: $0) }
    }()

    /// An EPUB with no readable chapters is an error state, never a blank reader surface.
    static func index(selectedChapter: Int, chapterCount: Int) -> Int? {
        guard chapterCount > 0 else { return nil }
        return min(max(selectedChapter, 0), chapterCount - 1)
    }

    /// `restored` is true once this open has applied its saved position: a reload then keeps the
    /// chapter on screen. If the converter library cannot answer, the saved or held chapter opens.
    static func openingIndex(in chapters: [EbookFulltext.Chapter], bookID: String, selectedChapter: Int,
                             restored: Bool, defaults: UserDefaults = .standard,
                             call: Call = ReaderInitialChapter.embeddedCall) -> Int? {
        if restored { return index(selectedChapter: selectedChapter, chapterCount: chapters.count) }
        struct Request: Encodable {
            let savedChapterIndex: Int?
            let currentChapterIndex: Int
            let chapterChars: [Int]
        }
        struct Target: Decodable { let chapterIndex: Int }
        let saved = ReaderProgressStore.read(bookId: bookID, defaults: defaults)?.chapterIndex
        do {
            let request = Request(savedChapterIndex: saved, currentChapterIndex: selectedChapter,
                                  chapterChars: chapters.map { $0.charCount ?? $0.text.count })
            return try JSONDecoder().decode(Target?.self, from: call(JSONEncoder().encode(request)))?.chapterIndex
        } catch {
            NSLog("Opening chapter rule unavailable: %@", error.localizedDescription)
            return index(selectedChapter: saved ?? selectedChapter, chapterCount: chapters.count)
        }
    }
}
