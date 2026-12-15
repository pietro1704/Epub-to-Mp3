import MediaPlayer
import XCTest
@testable import EpubToMp3

@MainActor
final class NowPlayingLeafTests: XCTestCase {
    /// One chapter file holds a part and its two subchapters, each half of the text.
    private let book: EbookFulltext = {
        func entry(_ title: String, _ position: Double?, _ children: [EbookFulltext.TocEntry] = []) -> EbookFulltext.TocEntry {
            .init(title: title, level: 1, chapterIndex: 1, children: children,
                  heading: position.map { .init(title: title, position: $0) })
        }
        return EbookFulltext(jobId: "preview-job-id", bookTitle: "Book", bookAuthor: nil,
                             chapters: [.init(index: 1, name: "Part", sourcePath: nil,
                                              text: String(repeating: "a", count: 1_000), html: nil, css: nil,
                                              charCount: 1_000, segments: nil)],
                             toc: [entry("Part", nil, [entry("First", 0), entry("Second", 0.5)])])
    }()

    func testTheNarratedSubchapterAndItsOwnTimesAreResolved() throws {
        let resolver = NowPlayingLeafResolver()
        resolver.cached = { [book] _ in book }

        let leaf = try XCTUnwrap(resolver.leaf(bookID: "leaf-book", chapterIndex: 0, audioStartOffset: 0,
                                               positionSeconds: 400, durationSeconds: 600))

        XCTAssertEqual(leaf.title, "Second")
        XCTAssertEqual(leaf.startSeconds, 300, accuracy: 1)
        XCTAssertEqual(leaf.durationSeconds, 300, accuracy: 1)
        XCTAssertEqual(leaf.elapsedSeconds, 100, accuracy: 1)
    }

    func testSystemNowPlayingShowsTheSubchapterInsteadOfTheChapter() {
        let player = AudioPlayer()
        player.nowPlayingLeaves.cached = { [book] _ in book }
        // Its first chapter is playable and lasts 180 seconds.
        player.updateSnapshot(JobSnapshot.previewSample)

        let info = player.makeNowPlayingInfo()

        XCTAssertEqual(info[MPMediaItemPropertyTitle] as? String, "First")
        let duration = info[MPMediaItemPropertyPlaybackDuration] as? TimeInterval ?? 0
        XCTAssertEqual(duration * Double(player.rate.rawValue), 90, accuracy: 1)
    }
}
