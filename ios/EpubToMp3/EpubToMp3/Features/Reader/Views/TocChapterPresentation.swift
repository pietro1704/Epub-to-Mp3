import Foundation

@MainActor
enum TocChapterPresentation {
    /// The active audio chapter is the listener's immediate context. When
    /// audio has not selected a chapter yet, preserve the reader's location.
    static func initialFocusChapterIndex(
        currentChapterIndex: Int,
        readingChapterIndex: Int?
    ) -> Int? {
        currentChapterIndex >= 0 ? currentChapterIndex : readingChapterIndex
    }
}
