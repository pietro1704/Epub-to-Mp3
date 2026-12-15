import XCTest
@testable import EpubToMp3

/// The cold-open route both readers share: cache judgement, source resolution and title repair.
@MainActor
final class ReaderOpenSessionTests: XCTestCase {
    private func payload(generated: Bool) -> EbookFulltext {
        EbookFulltext(jobId: "open-session", bookTitle: "Book", bookAuthor: nil, chapters: [
            .init(index: 1, name: generated ? "Chapter 1" : "Opening", text: "Some readable text here.",
                  html: nil, css: nil, charCount: 24, segments: nil),
        ])
    }

    func testAReadableCacheIsUsedWithoutOpeningTheSource() async throws {
        let session = ReaderOpenSession(document: ReaderDocument())
        let book = BookEntity(id: "open-session-cache-\(UUID().uuidString)", title: "Book", bookmark: Data([1]),
                              displayFilename: "book.epub", addedAt: Date(), fileType: .epub)
        let attempt = session.begin(book: book, generation: UUID()) { true }
        let cached = payload(generated: false)
        let opened = try await session.open(attempt, cached: cached,
            openSource: { _ in XCTFail("The source must stay closed"); throw CancellationError() },
            parseText: { _, _ in XCTFail("Nothing to parse"); throw CancellationError() })
        guard case .text(let text, let fromDisk) = opened.arrival else { return XCTFail("Expected text") }
        XCTAssertTrue(fromDisk)
        XCTAssertEqual(text.chapters.count, 1)
        XCTAssertFalse(opened.repairsTitles)
    }

    func testOnlyAFreshReadMarksGeneratedTitlesAsRepaired() {
        let key = "reader.titleRepairAttempted.open-session-\(UUID().uuidString)"
        let bookID = String(key.dropFirst("reader.titleRepairAttempted.".count))
        defer { UserDefaults.standard.removeObject(forKey: key) }
        ReaderOpenSession.Opened(arrival: .text(payload(generated: true), fromDisk: true), repairsTitles: true)
            .markTitlesRepairedIfRead(bookID: bookID)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: key))
        ReaderOpenSession.Opened(arrival: .text(payload(generated: true), fromDisk: false), repairsTitles: false)
            .markTitlesRepairedIfRead(bookID: bookID)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: key))
        ReaderOpenSession.Opened(arrival: .text(payload(generated: true), fromDisk: false), repairsTitles: true)
            .markTitlesRepairedIfRead(bookID: bookID)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: key))
    }
}
