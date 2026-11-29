import XCTest
@testable import EpubToMp3

/// A8-PDF-PAGE-LABEL-AND-REWIND: the player's PDF label belongs to the chapter being played, which is the
/// chapter the highlight is located in. Reader titles (zero-based) must never shift it to a neighbour.
@MainActor
final class PDFPlayerChapterTitleTests: XCTestCase {
    func testThePlayedPDFPageKeepsItsOwnLabel() {
        for base in [0, 1] {
            let chapters = (0..<3).map { index in
                JobSnapshot.Chapter(index: index + base, name: "Page \(index + 1)", status: "completed",
                                    downloadUrl: "page-\(index).wav", chars: 100, charsProcessed: 100,
                                    progressRatio: 1, durationSeconds: 60, startedAt: nil, completedAt: nil)
            }
            let snapshot = JobSnapshot(
                jobId: "pdf", state: "finished", bookTitle: "PDF", bookAuthor: nil, coverUrl: nil,
                coverMimeType: nil, engine: nil, voice: nil, language: "en", progressPercent: 100,
                chaptersTotal: 3, chaptersCompleted: 3, chapterProgress: chapters, outputs: nil,
                logUrl: nil, error: nil, lastActivityAt: nil, chapterIndexBase: base)
            let navigation = ChapterNavigationDecision()
            for index in 0..<3 { navigation.updateReaderChapterTitle("Page \(index + 1)", for: index) }
            for played in 0..<3 {
                for segmentMode in [true, false] {
                    XCTAssertEqual(
                        navigation.effectiveTitle(snapshot: snapshot, playbackChapters: segmentMode ? [] : chapters,
                                                  currentChapterIndex: played, isSegmentMode: segmentMode),
                        "Page \(played + 1)", "base \(base), segment mode \(segmentMode)")
                }
            }
        }
    }
}
