import XCTest
@testable import EpubToMp3

final class LibraryWholeBookDownloadTests: XCTestCase {
    private func snapshot(converted: [Int], total: Int?) -> JobSnapshot {
        var snapshot = JobSnapshot(
            jobId: "job", state: "completed", bookTitle: "Book", bookAuthor: nil, coverUrl: nil,
            coverMimeType: nil, engine: nil, voice: nil, language: nil, progressPercent: 100,
            chaptersTotal: converted.count, chaptersCompleted: converted.count,
            chapterProgress: converted.map {
                JobSnapshot.Chapter(index: $0, name: nil, status: "completed", downloadUrl: "file:///\($0).mp3",
                                    chars: nil, charsProcessed: nil, progressRatio: 1, durationSeconds: 1,
                                    startedAt: nil, completedAt: nil)
            },
            outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil, chapterIndexBase: 0)
        snapshot.sourceChaptersTotal = total
        return snapshot
    }

    func testAConvertedBookDownloadsEveryChapter() {
        XCTAssertEqual(LibraryWholeBookDownload.plan(for: snapshot(converted: [0, 1, 2], total: 3)),
                       .download(chapters: [0, 1, 2]))
    }

    func testAPartlyConvertedBookAlsoAsksForTheMissingChapters() {
        XCTAssertEqual(LibraryWholeBookDownload.plan(for: snapshot(converted: [1], total: 3)),
                       .download(chapters: [0, 1, 2]))
    }

    func testABookWithoutAudioGoesToTheConversionTab() {
        XCTAssertEqual(LibraryWholeBookDownload.plan(for: nil), .convert)
        XCTAssertEqual(LibraryWholeBookDownload.plan(for: snapshot(converted: [], total: 3)), .convert)
    }
}
