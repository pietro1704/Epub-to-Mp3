import Foundation

/// The smallest contents entry being narrated, as converter-core resolves it. Times are the
/// entry's own, in seconds of the playing chapter audio.
struct NowPlayingLeaf: Decodable, Equatable {
    let title: String
    let startSeconds: TimeInterval
    let durationSeconds: TimeInterval
    let elapsedSeconds: TimeInterval
}

/// Feeds converter-core the book's contents list and the playing chapter's audio; the rule
/// that picks the entry lives in Rust.
@MainActor
final class NowPlayingLeafResolver {
    private struct Entry: Encodable {
        let title: String
        let chapterIndex: Int?
        let fragment: String?
        let children: [Entry]
    }

    private struct Request: Encodable {
        let toc: [Entry]
        let anchors: [String: [String: Int]]
        let chapterIndex: Int
        let chapterTextLength: Int
        let audioStartOffset: Int
        let positionSeconds: TimeInterval
        let durationSeconds: TimeInterval
    }

    /// The book's reader text when it is already in memory; tests inject their own.
    var cached: (String) -> EbookFulltext? = { LocalFulltextCache.inMemoryPayload(bookId: $0) }
    private var loaded: (bookID: String, fulltext: EbookFulltext?)?

    /// `nil` when the book has no contents list (or its text is still loading), so callers
    /// keep the chapter's own title and times.
    func leaf(bookID: String, chapterIndex: Int, audioStartOffset: Int,
              positionSeconds: TimeInterval, durationSeconds: TimeInterval) -> NowPlayingLeaf? {
        guard durationSeconds > 0, let fulltext = fulltext(bookID: bookID),
              let toc = fulltext.toc, !toc.isEmpty,
              // The contents list counts chapters from 1, the playback queue from 0.
              let chapter = fulltext.chapters.first(where: { $0.index == chapterIndex + 1 }) else { return nil }
        let length = chapter.text.unicodeScalars.count
        var anchors: [String: [String: Int]] = [:]
        var count = 0
        func entries(_ toc: [EbookFulltext.TocEntry]) -> [Entry] {
            toc.map { entry in
                var fragment: String?
                if let heading = entry.heading, let number = entry.chapterIndex, number == chapter.index {
                    count += 1
                    fragment = "h\(count)"
                    anchors[String(number), default: [:]]["h\(count)"] = Int(heading.position * Double(length))
                }
                return Entry(title: entry.title, chapterIndex: entry.chapterIndex, fragment: fragment,
                             children: entries(entry.children))
            }
        }
        let request = Request(toc: entries(toc), anchors: anchors, chapterIndex: chapter.index,
                              chapterTextLength: length, audioStartOffset: audioStartOffset,
                              positionSeconds: positionSeconds, durationSeconds: durationSeconds)
        guard let data = try? JSONEncoder().encode(request),
              let answer = try? ConverterFFIAdapter.shared.nowPlayingLeafJSON(request: data) else { return nil }
        return try? JSONDecoder().decode(NowPlayingLeaf.self, from: answer)
    }

    private func fulltext(bookID: String) -> EbookFulltext? {
        if let fulltext = cached(bookID) { return fulltext }
        if loaded?.bookID == bookID { return loaded?.fulltext }
        loaded = (bookID, nil)
        Task { [weak self] in
            let fulltext = await Task.detached(priority: .utility) { LocalFulltextCache.read(bookId: bookID) }.value
            if self?.loaded?.bookID == bookID { self?.loaded = (bookID, fulltext) }
        }
        return nil
    }
}
