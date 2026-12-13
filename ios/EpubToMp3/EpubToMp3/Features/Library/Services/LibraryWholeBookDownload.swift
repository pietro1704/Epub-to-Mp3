import Foundation

/// What the library's "Download whole book" does for one book.
enum LibraryWholeBookDownload: Equatable {
    /// The book has converted audio: keep these chapters offline, converting only the missing ones.
    case download(chapters: [Int])
    /// Nothing was converted yet: the Conversion tab shows the book and waits for the user.
    case convert

    static func plan(for snapshot: JobSnapshot?) -> LibraryWholeBookDownload {
        guard let snapshot, !snapshot.playableChapters.isEmpty,
              let total = snapshot.sourceChaptersTotal ?? snapshot.chaptersTotal, total > 0 else { return .convert }
        return .download(chapters: Array(0..<total))
    }
}
