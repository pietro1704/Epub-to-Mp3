import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

/// A background conversion is never cancelled without the user's consent: the system's deadlines pause it
/// (the process is suspended) and a relaunch resumes it from its checkpoint.
@MainActor
final class ConversionBackgroundContinuationTests: XCTestCase {
    @MainActor
    private final class FakePlatform: ConversionBackgroundPlatform {
        var opened = 0
        var ended: [Int] = []
        var expire: (@MainActor () -> Void)?
        var finished: [(String, Bool)] = []
        var progress: [Double?] = []
        var started: [String] = []

        func beginWindow(onExpire: @escaping @MainActor () -> Void) -> Int? {
            opened += 1
            expire = onExpire
            return opened
        }
        func endWindow(_ token: Int) { ended.append(token) }
        func jobStarted(jobID: String, title: String) { started.append(jobID) }
        func jobProgress(jobID: String, fraction: Double?, detail: String?) { progress.append(fraction) }
        func jobFinished(jobID: String, success: Bool) { finished.append((jobID, success)) }
    }

    func testOneWindowCoversEveryRunningJobAndClosesWithTheLast() {
        let platform = FakePlatform()
        let continuation = ConversionBackgroundContinuation(platform: platform)
        continuation.jobStarted(jobID: "a", title: "A")
        continuation.jobStarted(jobID: "b", title: "B")
        XCTAssertEqual(platform.opened, 1)
        continuation.jobFinished(jobID: "a", success: true)
        XCTAssertTrue(platform.ended.isEmpty)
        continuation.jobFinished(jobID: "b", success: true)
        XCTAssertEqual(platform.ended, [1])
        XCTAssertFalse(continuation.hasOpenWindow)
    }

    func testReaderStreamingNeverPresentsSystemProgress() {
        let platform = FakePlatform()
        let continuation = ConversionBackgroundContinuation(platform: platform)
        continuation.jobStarted(jobID: "stream", title: "S", origin: .readerStreaming)
        continuation.jobStarted(jobID: "manual", title: "M", origin: .manual)
        XCTAssertEqual(platform.started, ["manual"], "Only a manual conversion shows the system progress UI")
        continuation.jobProgress(jobID: "stream", fraction: 0.5)
        continuation.jobProgress(jobID: "manual", fraction: 0.25)
        XCTAssertEqual(platform.progress, [0.25])
        continuation.jobFinished(jobID: "stream", success: true)
        continuation.jobFinished(jobID: "manual", success: true)
        XCTAssertEqual(platform.finished.map(\.0), ["manual"])
    }

    func testAnExpiredWindowEndsTheWindowButNeverTheJob() {
        let platform = FakePlatform()
        let continuation = ConversionBackgroundContinuation(platform: platform)
        continuation.jobStarted(jobID: "a", title: "A")
        platform.expire?()
        XCTAssertEqual(platform.ended, [1], "The expired window must be returned to the system")
        XCTAssertEqual(continuation.activeJobs, ["a"], "Expiry pauses the conversion; it never ends or cancels it")
        XCTAssertTrue(platform.finished.isEmpty, "No failure or cancellation may be reported for an expiry")
        XCTAssertTrue(continuation.windowLapsed)
    }

    func testAJobFinishingAfterExpiryDoesNotEndTheWindowTwice() {
        let platform = FakePlatform()
        let continuation = ConversionBackgroundContinuation(platform: platform)
        continuation.jobStarted(jobID: "a", title: "A")
        platform.expire?()
        continuation.jobFinished(jobID: "a", success: true)
        XCTAssertEqual(platform.ended, [1])
    }

    func testReturningToTheForegroundReopensALapsedWindowForTheRunningJob() {
        let platform = FakePlatform()
        let continuation = ConversionBackgroundContinuation(platform: platform)
        continuation.jobStarted(jobID: "a", title: "A")
        platform.expire?()
        continuation.jobStarted(jobID: "b", title: "B")
        XCTAssertEqual(platform.opened, 1, "A lapsed window is not requested again while in the background")
        continuation.appBecameActive()
        XCTAssertEqual(platform.opened, 2)
        XCTAssertFalse(continuation.windowLapsed)
    }

    func testForegroundWithoutAJobOpensNothing() {
        let platform = FakePlatform()
        ConversionBackgroundContinuation(platform: platform).appBecameActive()
        XCTAssertEqual(platform.opened, 0)
    }

    func testProgressOfAnUnknownJobIsIgnored() {
        let platform = FakePlatform()
        let continuation = ConversionBackgroundContinuation(platform: platform)
        continuation.jobProgress(jobID: "ghost", fraction: 0.5)
        XCTAssertTrue(platform.progress.isEmpty)
    }

    // MARK: - Relaunch after the system ended the process

    private func makeStore() throws -> (BookConversionRecoveryStore, URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("book.epub")
        try Data("immutable source".utf8).write(to: source)
        return (BookConversionRecoveryStore(root: root), root, source)
    }

    func testAJobTheProcessNeverFinishedIsResumedAtTheNextLaunch() async throws {
        let (firstProcess, root, source) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let jobID = UUID().uuidString
        try FileManager.default.createDirectory(at: root.appendingPathComponent(jobID), withIntermediateDirectories: true)
        let bookID = try await firstProcess.begin(bookURL: source, jobID: jobID, options: ConversionOptions(engine: "piper"))
        // The process ends here: no finish().
        let nextLaunch = BookConversionRecoveryStore(root: root)
        var resumed: [(String, ConversionOptions)] = []
        let resumer = InterruptedConversionResumer(store: nextLaunch) { book, options in resumed.append((book, options)) }
        let books = await resumer.resumeOnce()
        XCTAssertEqual(books, [bookID])
        XCTAssertEqual(resumed.first?.1.recoveryJobID, jobID)
        let again = await resumer.resumeOnce()
        XCTAssertTrue(again.isEmpty, "Resume runs once per launch")
    }

    func testACancelledOrFailedJobIsNeverResumedBehindTheUsersBack() async throws {
        let (store, root, source) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let jobID = UUID().uuidString
        try FileManager.default.createDirectory(at: root.appendingPathComponent(jobID), withIntermediateDirectories: true)
        let bookID = try await store.begin(bookURL: source, jobID: jobID, options: nil)
        try await store.finish(bookID: bookID, jobID: jobID, succeeded: false)
        let resumer = InterruptedConversionResumer(store: BookConversionRecoveryStore(root: root)) { _, _ in
            XCTFail("An explicit cancellation must stay cancelled")
        }
        let books = await resumer.resumeOnce()
        XCTAssertTrue(books.isEmpty)
    }

    func testAJobThatKeepsEndingTheProcessStopsResumingAutomatically() async throws {
        let (store, root, source) = try makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var job = UUID().uuidString
        try FileManager.default.createDirectory(at: root.appendingPathComponent(job), withIntermediateDirectories: true)
        var options: ConversionOptions? = nil
        var launch = store
        for _ in 0..<InterruptedConversionResumer.maximumAutomaticResumes + 1 {
            _ = try await launch.begin(bookURL: source, jobID: job, options: options)
            launch = BookConversionRecoveryStore(root: root)
            let next = UUID().uuidString
            try FileManager.default.createDirectory(at: root.appendingPathComponent(next), withIntermediateDirectories: true)
            options = ConversionOptions()
            options?.recoveryJobID = job
            job = next
        }
        let resumer = InterruptedConversionResumer(store: launch) { _, _ in XCTFail("Crash loop") }
        let books = await resumer.resumeOnce()
        XCTAssertTrue(books.isEmpty)
    }
}
