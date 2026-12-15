import Foundation

/// The content a reader owns for one open book, shared by the iOS and Mac
/// readers. Subclasses keep presentation identifiers, while ReaderOpenSession
/// owns the lifetime of source access and cache arrivals.
@MainActor
class ReaderDocument {
    var fulltext: EbookFulltext? {
        get { namedFulltext }
        set { namedFulltext = newValue?.applyingChapterNames(chapterNames) }
    }
    private var namedFulltext: EbookFulltext?
    /// The open book's chapter name overrides.
    var chapterNames: [Int: String] = [:] {
        didSet { namedFulltext = namedFulltext?.applyingChapterNames(chapterNames) }
    }
    var activePreparedChapter: PreparedReaderChapterStore.Snapshot?
    var lastPreparedChapterOrdinal: Int?
    var registeredFontURLs: [URL] = []
    var selectedChapter: Int = 0 {
        didSet { if selectedChapter != oldValue { DeviceLog.log("reader", "chapter", ["ordinal": selectedChapter]) } }
    }
    var hasRestoredInitialPosition: Bool = false
    let openJourney = ReaderOpenJourney()

    var fontDirectoryURL: URL? { registeredFontURLs.first?.deletingLastPathComponent() }

    /// A load is current only for the generation and book that started it.
    /// This compares identity only. ReaderOpenSession checks cancellation
    /// when a load resumes after asynchronous work.
    static func isCurrentLoad<Generation: Equatable>(
        generation: Generation, current: Generation?, bookID: String, currentBookID: String?
    ) -> Bool {
        generation == current && currentBookID == bookID
    }

    func chapter(at ordinal: Int) -> EbookFulltext.Chapter? {
        if let fulltext { return fulltext.chapters.indices.contains(ordinal) ? fulltext.chapters[ordinal] : nil }
        return activePreparedChapter?.chapterOrdinal == ordinal ? activePreparedChapter?.chapter : nil
    }

    var tocRows: [ReaderTocRow] {
        guard let fulltext else { return [] }
        return ReaderTocFlattener.rows(toc: fulltext.toc, chapters: fulltext.chapters)
    }
}
