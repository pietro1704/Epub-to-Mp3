import Foundation
import XCTest
@testable import EpubToMp3

/// APPLE-GO-TO-READING-REVEALS-PLACE: one test per audio ownership verdict, shared by iPhone, iPad and Mac.
@MainActor
final class ReaderGoToReadingTargetTests: XCTestCase {
    private var root: URL!
    private var outputs: RustConversionOutputStore!
    private var defaults: UserDefaults!
    private var suite: String!
    private var player: AudioPlayer!

    override func setUp() async throws {
        suite = "go-to-reading-\(UUID().uuidString)"
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(suite, isDirectory: true).resolvingSymlinksInPath()
        outputs = RustConversionOutputStore(root: root)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set("playing", forKey: AudioPlayer.currentBookIDDefaultsKey)
        // The anchor takes the book being read before the playing one.
        ReaderSessionState.setCurrentlyReading(bookID: "playing", defaults: defaults)
        player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
    }

    override func tearDown() async throws {
        player.stop()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func play(job: String) throws {
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"\(job)","state":"finished","chapterIndexBase":0,"chapterProgress":[
                {"index":2,"status":"completed","downloadUrl":"file:///tmp/three.mp3"}]}
            """.utf8)))
        player.services.observation.publishCurrentChapter()
    }

    private func convert(_ id: String, book: String, source: String) async throws {
        let lease = try await outputs.begin(bookID: book, jobID: id, cancel: {})
        let records = root.appendingPathComponent(".jobs", isDirectory: true)
        try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["job_id": id, "metadata": ["input": source]])
            .write(to: records.appendingPathComponent("\(id).json"))
        await outputs.finish(lease)
    }

    private func target() -> ReaderGoToReadingTarget {
        ReaderGoToReadingTarget(player: player, bookID: "playing", outputs: outputs)
    }

    func testAnUnrecordedOwnerGoesToTheNarrationOfTheBookBeingPlayed() throws {
        try play(job: "no-record")
        // The narration was started from this book, as the automatic follow requires.
        defaults.set(2, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        player.rememberReaderPlaybackAnchor()
        XCTAssertTrue(player.isPlaybackForReaderBook("playing"))

        switch target() {
        case .narration(let location): XCTAssertEqual(location.chapterIndex, 2)
        case .chapterStart(let index): XCTAssertEqual(index, 2)
        default: XCTFail("The saved position shows the old page")
        }
    }

    func testAConverterAxisRecordKeepsTheSavedPositionWithoutResumingFollow() async throws {
        try await convert("manual", book: "playing", source: "/books/a.epub")
        try play(job: "manual")

        guard case .savedPositionNotFollowing = target() else {
            return XCTFail("The converter's chapter index names another chapter in the reader")
        }
    }

    func testARecordOfAnotherBookDoesNotMoveTheReader() async throws {
        try await convert("foreign", book: "another", source: "/books/b.pdf")
        try play(job: "foreign")

        guard case .otherBook = target() else { return XCTFail("The audio is another book's") }
    }
}
