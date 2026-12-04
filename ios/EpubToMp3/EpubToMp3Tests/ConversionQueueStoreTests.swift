#if os(iOS)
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
#endif
