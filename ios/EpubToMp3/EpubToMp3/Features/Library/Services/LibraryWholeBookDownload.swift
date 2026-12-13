import Foundation

/// What the library's "Download whole book" does for one book.
enum LibraryWholeBookDownload: Equatable {
    /// The book has converted audio: keep these chapters offline, converting only the missing ones.
    case download(chapters: [Int])
    /// Nothing was converted yet: the Conversion tab shows the book and waits for the user.
    case convert

    /// converter-core decides which chapters "whole book" means.
    static func plan(for snapshot: JobSnapshot?) -> LibraryWholeBookDownload {
        guard let snapshot else { return .convert }
        let total = (snapshot.sourceChaptersTotal ?? snapshot.chaptersTotal).flatMap(UInt32.init(exactly:))
        let request = Request(wholeBook: .init(
            total: total, converted: snapshot.playableChapters.compactMap { UInt32(exactly: $0.index) }))
        do {
            let reply = try ConverterFFIAdapter.shared.chapterDownloadsJSON(request: JSONEncoder().encode(request))
            guard let chapters = try JSONDecoder().decode(Reply.self, from: reply).wholeBook else { return .convert }
            return .download(chapters: chapters)
        } catch {
            NSLog("Whole book download plan failed: %@", error.localizedDescription)
            return .convert
        }
    }

    private struct Request: Encodable {
        struct WholeBook: Encodable {
            let total: UInt32?
            let converted: [UInt32]
        }
        var events: [String] = []
        let wholeBook: WholeBook
    }

    private struct Reply: Decodable {
        let wholeBook: [Int]?
    }
}
