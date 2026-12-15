import XCTest
@testable import EpubToMp3

/// The queue rules live in Rust; these tests drive them through the app's store.
@MainActor
final class ConversionQueueStoreTests: XCTestCase {
    private func makeStore(_ defaults: UserDefaults? = nil) throws -> (ConversionQueueStore, UserDefaults) {
        let suite = "ConversionQueueStoreTests.\(UUID().uuidString)"
        let defaults = try defaults ?? XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return (ConversionQueueStore(defaults: defaults), defaults)
    }

    func testOneConversionRunsAtATimeAndHistoryKeepsTheCurrentFirst() throws {
        let (store, _) = try makeStore()
        store.add(id: "a", title: "Book A", source: "/a.epub")
        store.add(id: "b", title: "Book B", source: "/b.epub")
        XCTAssertEqual(store.summary.next, "a")
        store.start("a")
        store.start("b")
        XCTAssertEqual(store.summary.current, "a")
        XCTAssertNil(store.summary.next)
        store.progress("a", ratio: 0.4)
        XCTAssertEqual(store.entry("a")?.progress ?? 0, 0.4, accuracy: 0.0001)
        store.complete("a", jobID: "job-a")
        XCTAssertEqual(store.summary.next, "b")
        XCTAssertEqual(store.rows.map(\.id), ["b", "a"], "Waiting first, then the finished history")
        XCTAssertEqual(store.entry("a")?.jobId, "job-a")
    }

    func testSessionEndIsToldToTheQueueForTheRunningAttemptOnly() throws {
        let (store, _) = try makeStore()
        for id in ["a", "b", "c"] { store.add(id: id, title: id, source: "/\(id).epub") }
        store.start("a")
        store.finish("a", attempt: 7, phase: .completed, jobID: "stale", error: "")
        XCTAssertEqual(store.summary.current, "a", "An obsolete attempt does not end the running one")
        store.finish("a", attempt: 0, phase: .completed, jobID: nil, error: "no job")
        XCTAssertEqual(store.entry("a")?.state, .failed)
        store.start("b")
        store.finish("b", attempt: 0, phase: .cancelled, jobID: nil, error: "")
        XCTAssertEqual(store.entry("b")?.state, .cancelled)
        store.start("c")
        store.finish("c", attempt: 0, phase: .completed, jobID: "job-c", error: "")
        XCTAssertEqual(store.entry("c")?.jobId, "job-c")
    }

    func testStateSurvivesARestartAndARunningConversionIsCancelled() throws {
        let (store, defaults) = try makeStore()
        store.add(id: "a", title: "Book A", source: "/a.epub", payload: ["chapters": "2-4"])
        store.add(id: "b", title: "Book B", source: "/b.epub")
        store.start("a")
        let relaunched = ConversionQueueStore(defaults: defaults)
        relaunched.recover()
        XCTAssertEqual(relaunched.entry("a")?.state, .cancelled)
        XCTAssertEqual(relaunched.entry("b")?.state, .queued)
        XCTAssertEqual(relaunched.summary.next, "b")
        XCTAssertEqual(relaunched.entry("a")?.payload?["chapters"], "2-4")
    }

    func testPausedJobsKeepTheirOrderAndAreSkippedUntilResumed() throws {
        let (store, defaults) = try makeStore()
        for id in ["a", "b", "c"] { store.add(id: id, title: id, source: "/\(id).epub") }
        store.move("c", to: 0)
        store.pause("c")
        XCTAssertEqual(store.rows.map(\.id), ["c", "a", "b"])
        XCTAssertEqual(store.summary.next, "a")

        let reopened = ConversionQueueStore(defaults: defaults)
        reopened.recover()
        XCTAssertEqual(reopened.entry("c")?.state, .paused)
        reopened.resume("c")
        XCTAssertEqual(reopened.summary.next, "c")
        XCTAssertEqual(reopened.rows.map(\.id), ["c", "a", "b"])
    }

    func testLateCompletionFromBeforePauseCannotFinishTheNewAttempt() throws {
        let (store, _) = try makeStore()
        store.add(id: "a", title: "A", source: "/a.epub")
        store.start("a")
        let previous = try XCTUnwrap(store.entry("a")).attempt ?? 0
        store.pause("a", jobID: "previous-job")
        XCTAssertEqual(store.entry("a")?.resumeJobID, "previous-job")
        store.resume("a")
        XCTAssertEqual(store.entry("a")?.resumeJobID, "previous-job")
        store.start("a")
        let current = try XCTUnwrap(store.entry("a")?.attempt)
        XCTAssertGreaterThan(current, previous)

        store.progress("a", ratio: 0.9, attempt: previous)
        store.complete("a", jobID: "stale", attempt: previous)
        store.cancel("a", attempt: previous)
        XCTAssertEqual(store.entry("a")?.state, .running)
        XCTAssertNil(store.entry("a")?.jobId)
        XCTAssertNotEqual(store.entry("a")?.progress, 0.9)
        store.complete("a", jobID: "current", attempt: current)
        XCTAssertEqual(store.entry("a")?.jobId, "current")
    }

    func testRemoveAndClearFinishedKeepTheRunningOne() throws {
        let (store, _) = try makeStore()
        for id in ["a", "b", "c"] { store.add(id: id, title: id, source: "/\(id).epub") }
        store.start("a")
        store.remove("a")
        store.remove("b")
        XCTAssertEqual(store.rows.map(\.id), ["a", "c"])
        store.fail("a", error: "boom")
        store.clearFinished()
        XCTAssertEqual(store.rows.map(\.id), ["c"])
    }
}
