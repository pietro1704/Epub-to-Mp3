import Foundation

/// The one write of the saved text position, shared by the Mac and iOS readers; each keeps only its geometry.
enum ReaderPositionTransaction {
    /// Until the saved position is applied the reader only holds defaults (chapter 0, offset 0); writing them
    /// back would replace where the user stopped. converter-core owns the rule.
    @discardableResult
    static func save(bookID: String, chapterIndex: Int, chapterCount: Int?, restoreResolved: Bool,
                     offsetFraction: Double, characterOffset: Int?,
                     policy: ReadingPositionPolicy, defaults: UserDefaults = .standard) -> Bool {
        guard policy.shouldWrite(restoreResolved: restoreResolved, chapterIndex: chapterIndex,
                                 chapterCount: chapterCount) else { return false }
        ReaderProgressStore.save(bookId: bookID, chapterIndex: chapterIndex, offsetFraction: offsetFraction,
                                 characterOffset: characterOffset, defaults: defaults)
        return true
    }
}
