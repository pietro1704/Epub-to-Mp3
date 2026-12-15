import XCTest
@testable import EpubToMp3

@MainActor
final class BookDownloadActionTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var enqueued: [String] = []
    private var loaded: [String] = []
    private var alerts = 0
    private var keptChapters: [[Int]] = []

    override func setUp() {
        super.setUp()
        suite = "BookDownload.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        enqueued = []
        loaded = []
        alerts = 0
        keptChapters = []
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func book(id: String = "book-a", title: String = "Shared title", lastJobId: String?) -> BookEntity {
        BookEntity(id: id, title: title, bookmark: Data([1]), displayFilename: "\(id).epub",
                   addedAt: .distantPast, lastJobId: lastJobId)
    }

    private func snapshot(jobID: String, title: String = "Shared title", playable: Bool = true) -> JobSnapshot {
        JobSnapshot(jobId: jobID, state: "finished", bookTitle: title, bookAuthor: nil, coverUrl: nil,
            coverMimeType: nil, engine: nil, voice: nil, language: nil, progressPercent: 100,
            chaptersTotal: 1, chaptersCompleted: 1,
            chapterProgress: [.init(index: 0, name: "Chapter", status: "completed",
                downloadUrl: playable ? "file:///tmp/\(jobID)/chapter.mp3" : nil, chars: 10, charsProcessed: 10,
                progressRatio: 1, durationSeconds: 5, startedAt: nil, completedAt: nil)],
            outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil)
    }

    private func library(_ books: [BookEntity]) throws -> LibraryStore {
        defaults.set(try JSONEncoder().encode(books), forKey: "library")
        return LibraryStore(defaults: defaults, defaultsKey: "library")
    }

    private func action(library: LibraryStore, current: JobSnapshot? = nil,
                        owner: (bookID: String, jobID: String)? = nil,
                        persisted: [String: JobSnapshot] = [:],
                        onLoad: @escaping () -> Void = {}) -> BookDownloadAction {
        BookDownloadAction(
            library: library,
            currentSnapshot: { current },
            streamingOwner: { owner },
            presentUnavailable: { [unowned self] in self.alerts += 1 },
            loadSnapshot: { [unowned self] jobID in
                self.loaded.append(jobID)
                onLoad()
                return persisted[jobID]
            },
            keep: { [unowned self] _, snapshot, chapters in
                self.enqueued.append(snapshot.jobId)
                self.keptChapters.append(chapters)
            },
            enqueue: { [unowned self] snapshot in self.enqueued.append(snapshot.jobId) })
    }

    func testBookWithLastJobEnqueuesItsPersistedSnapshot() async throws {
        let store = try library([book(lastJobId: "job-a")])
        let enqueuedAny = await action(library: store, persisted: ["job-a": snapshot(jobID: "job-a")])
            .download(bookID: "book-a")
        XCTAssertTrue(enqueuedAny)
        XCTAssertEqual(loaded, ["job-a"])
        XCTAssertEqual(enqueued, ["job-a"])
        XCTAssertEqual(alerts, 0)
    }

    func testRetainedEmbeddedAudioOfTheSameBookIsEnqueuedWithoutALastJob() async throws {
        let store = try library([book(lastJobId: nil)])
        let embedded = snapshot(jobID: "embedded-book-a")
        let enqueuedAny = await action(library: store, current: embedded).download(bookID: "book-a")
        XCTAssertTrue(enqueuedAny)
        XCTAssertEqual(enqueued, ["embedded-book-a"])
        XCTAssertEqual(alerts, 0)
        // Another book's retained audio is never taken, even with the same title.
        enqueued = []
        let otherStore = try library([book(id: "book-b", lastJobId: nil)])
        let notEnqueued = await action(library: otherStore, current: embedded).download(bookID: "book-b")
        XCTAssertFalse(notEnqueued)
        XCTAssertEqual(enqueued, [])
        XCTAssertEqual(alerts, 1)
    }

    func testPlayerSnapshotMatchingOnlyByTitleIsNeverEnqueued() async throws {
        let other = snapshot(jobID: "other-book-job")
        let unconverted = try library([book(lastJobId: nil)])
        let withoutJob = await action(library: unconverted, current: other).download(bookID: "book-a")
        XCTAssertFalse(withoutJob)
        XCTAssertEqual(enqueued, [])
        XCTAssertEqual(alerts, 1, "A same-title player snapshot must not stand in for a missing conversion")

        let converted = try library([book(lastJobId: "job-a")])
        let withJob = await action(library: converted, current: other,
                                   owner: (bookID: "another-book", jobID: "other-book-job"),
                                   persisted: ["job-a": snapshot(jobID: "job-a")]).download(bookID: "book-a")
        XCTAssertTrue(withJob)
        XCTAssertEqual(enqueued, ["job-a"], "The book's own job is enqueued, not the same-title player job")
    }

    func testLiveStreamingSnapshotOwnedByTheBookIsEnqueuedWithoutLoading() async throws {
        let store = try library([book(lastJobId: nil)])
        let live = snapshot(jobID: "live-job")
        let result = await action(library: store, current: live,
                                  owner: (bookID: "book-a", jobID: "live-job")).download(bookID: "book-a")
        XCTAssertTrue(result)
        XCTAssertEqual(loaded, [])
        XCTAssertEqual(enqueued, ["live-job"])
    }

    func testMissingOrUnplayableSnapshotShowsTheAlert() async throws {
        let store = try library([book(lastJobId: "job-a")])
        let missing = await action(library: store).download(bookID: "book-a")
        let unplayable = await action(library: store, persisted: ["job-a": snapshot(jobID: "job-a", playable: false)])
            .download(bookID: "book-a")
        let mismatched = await action(library: store, persisted: ["job-a": snapshot(jobID: "job-b")])
            .download(bookID: "book-a")
        XCTAssertFalse(missing || unplayable || mismatched)
        XCTAssertEqual(enqueued, [])
        XCTAssertEqual(alerts, 3)
    }

    func testBookReconvertedWhileLoadingIsNotEnqueued() async throws {
        let original = book(lastJobId: "job-a")
        let store = try library([original])
        var reconverted = original
        reconverted.lastJobId = "job-b"
        let result = await action(library: store, persisted: ["job-a": snapshot(jobID: "job-a")],
                                  onLoad: { store.update(reconverted) }).download(bookID: "book-a")
        XCTAssertFalse(result)
        XCTAssertEqual(enqueued, [])
        XCTAssertEqual(alerts, 0)
    }

    func testPartlyConvertedBookAlsoKeepsTheMissingChapters() async throws {
        let store = try library([book(lastJobId: "job-a")])
        var partly = snapshot(jobID: "job-a")
        partly.sourceChaptersTotal = 3
        let result = await action(library: store, persisted: ["job-a": partly]).download(bookID: "book-a")
        XCTAssertTrue(result)
        XCTAssertEqual(keptChapters, [[0, 1, 2]])
    }

    func testDownloadContinuesACancelledConversionInsteadOfAskingToConvert() async throws {
        let store = try library([book(lastJobId: nil)])
        var resumed: [String] = []
        var subject = action(library: store, persisted: ["job-a": snapshot(jobID: "job-a")])
        subject.resume = { bookID in
            resumed.append(bookID)
            store.recordConversion(jobId: "job-a", for: bookID)
            return true
        }
        let started = await subject.download(bookID: "book-a")
        XCTAssertTrue(started)
        XCTAssertEqual(resumed, ["book-a"])
        XCTAssertEqual(enqueued, ["job-a"])
        XCTAssertEqual(alerts, 0)
    }

    func testResumeRunsOnlyACancelledConversionWithItsCheckpoint() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("book.epub")
        try Data("book".utf8).write(to: file)
        let store = BookConversionRecoveryStore(root: root)
        let jobID = UUID().uuidString
        let bookID = try await store.begin(bookURL: file, jobID: jobID, options: nil)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(jobID), withIntermediateDirectories: true)
        var jobs: [String?] = []
        let subject = CancelledConversionResume(
            store: store, run: { _, options in jobs.append(options.recoveryJobID) },
            onError: { XCTFail("\($0)") })
        let whileRunning = await subject.resume(bookID: bookID)
        XCTAssertFalse(whileRunning, "A conversion that is still running is not started twice")
        try await store.finish(bookID: bookID, jobID: jobID, succeeded: false)
        let resumed = await subject.resume(bookID: bookID)
        XCTAssertTrue(resumed)
        XCTAssertEqual(jobs, [jobID])
    }

    func testRequestReplacedWhileLoadingDoesNothing() async throws {
        let store = try library([book(lastJobId: "job-a")])
        var replaced = false
        var subject = action(library: store, persisted: ["job-a": snapshot(jobID: "job-a")],
                             onLoad: { replaced = true })
        subject.isCurrent = { !replaced }
        let result = await subject.download(bookID: "book-a")
        XCTAssertFalse(result)
        XCTAssertEqual(enqueued, [])
        XCTAssertEqual(alerts, 0)
    }

    func testUnknownBookDoesNothing() async throws {
        let store = try library([book(lastJobId: "job-a")])
        let result = await action(library: store).download(bookID: "missing-book")
        XCTAssertFalse(result)
        XCTAssertEqual(loaded, [])
        XCTAssertEqual(alerts, 0)
    }
}
