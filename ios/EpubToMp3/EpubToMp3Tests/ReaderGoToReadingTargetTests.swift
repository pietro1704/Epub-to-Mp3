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

    /// CONVERTER-AXIS-NARRATED-CHAPTER: the converter's chapter 2 is the reader's chapter 4.
    private func mapConverterChapters() throws {
        let map = try JSONDecoder().decode(ReaderConversionChapterMap.self,
            from: Data(#"{"coreToReader":{"0":0,"1":2,"2":4},"coreTextChars":{}}"#.utf8))
        player.playbackClock.audioOutput.rustOutputs = outputs
        player.playbackClock.audioOutput.converterChapterMap = { _ in map }
    }

    private func hear(chapter: Int) {
        let output = player.playbackClock.audioOutput
        output.didMountQueue(for: player.snapshot?.jobId)
        let item = NSObject()
        for seconds in [1.0, 1.1] {
            output.sample(item: ObjectIdentifier(item), seconds: seconds, isOutputting: true,
                position: .init(chapterIndex: chapter, seconds: seconds, duration: 10, sentenceID: nil,
                                itemSeconds: seconds, itemDuration: 10))
        }
    }

    func testConverterAxisAudioGoesToTheReadersChapter() async throws {
        try await convert("manual", book: "playing", source: "/books/a.epub")
        try mapConverterChapters()
        try play(job: "manual")

        var narrated: Int?
        for _ in 0..<60 where narrated == nil {
            switch target() {
            case .narration(let location): narrated = location.chapterIndex
            case .chapterStart(let index): narrated = index
            default: try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        XCTAssertEqual(narrated, 4, "Go to reading must open the narrated chapter, not the converter's number")
    }

    func testConfirmedConverterAxisOutputIsPublishedOnTheReadersAxis() async throws {
        try await convert("manual", book: "playing", source: "/books/a.epub")
        try mapConverterChapters()
        try play(job: "manual")

        var published: Int?
        for _ in 0..<60 where published != 4 {
            hear(chapter: 2)
            published = player.playbackClock.audioOutput.position?.chapterIndex
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(published, 4, "Highlight and follow read this position")
    }

    func testConverterAxisOutputWithoutAMapNamesNoChapter() async throws {
        try await convert("manual", book: "playing", source: "/books/a.epub")
        player.playbackClock.audioOutput.rustOutputs = outputs
        try play(job: "manual")
        hear(chapter: 2)

        XCTAssertNil(player.playbackClock.audioOutput.position, "The reader must not follow a guessed chapter")
        XCTAssertNil(ReaderPlaybackLocation.chapterIndex(player: player))
    }

    /// Paused, nothing else ticks: the arriving map must itself refresh the reader, on every Apple client.
    func testAMapArrivingWhilePausedRefreshesTheReaderSoItCanOfferToResume() async throws {
        try await convert("manual", book: "playing", source: "/books/a.epub")
        let map = try JSONDecoder().decode(ReaderConversionChapterMap.self,
            from: Data(#"{"coreToReader":{"0":0,"1":2,"2":4},"coreTextChars":{}}"#.utf8))
        let (maps, deliver) = AsyncStream<ReaderConversionChapterMap>.makeStream()
        player.playbackClock.audioOutput.rustOutputs = outputs
        player.playbackClock.audioOutput.converterChapterMap = { _ in
            var iterator = maps.makeAsyncIterator()
            return await iterator.next()
        }
        try play(job: "manual")
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(player.narrationHasReaderChapters)

        var offers: [Bool] = []
        let follower = ReaderNarrationFollower(jumps: player.narrationJumps.eraseToAnyPublisher(),
                                               isNarrating: { false }, follow: {})
        follower.observe(player, pages: ReaderPageSource(current: { nil }, narrated: { _ in nil }), onJump: {},
                         refresh: { [player = player!] in offers.append(player.narrationHasReaderChapters) })
        defer { follower.stop() }
        try await Task.sleep(nanoseconds: 700_000_000)
        offers.removeAll()

        deliver.yield(map)
        for _ in 0..<40 where !offers.contains(true) { try await Task.sleep(nanoseconds: 50_000_000) }

        XCTAssertTrue(offers.contains(true), "The resume button would stay hidden")
    }

    func testARecordOfAnotherBookDoesNotMoveTheReader() async throws {
        try await convert("foreign", book: "another", source: "/books/b.pdf")
        try play(job: "foreign")

        guard case .otherBook = target() else { return XCTFail("The audio is another book's") }
    }
}
