#if os(iOS) && compiler(>=6.2)
import XCTest
import BackgroundTasks
@testable import EpubToMp3

/// BackgroundTasks aborts the app when a continued-processing request is submitted without a registered launch
/// handler. On iOS 27 the system refuses the literal wildcard handler, so each job must register its own
/// identifier before it is submitted. The fake scheduler behaves like the system: it refuses the wildcard and
/// records a violation (the real abort) for a submit without a registered identifier.
@available(iOS 26.0, *)
@MainActor
final class ContinuedProcessingRegistrationTests: XCTestCase {
    private final class SystemLikeScheduler: ContinuedProcessingScheduling {
        var registered: Set<String> = []
        var submitted: [String] = []
        var violations: [String] = []

        func register(identifier: String, handler: @escaping @Sendable (BGTask) -> Void) -> Bool {
            if identifier.hasSuffix("*") { return false }
            registered.insert(identifier)
            return true
        }

        func submit(identifier: String, title: String, subtitle: String) throws {
            if !registered.contains(identifier) { violations.append(identifier) }
            submitted.append(identifier)
        }
    }

    func testSubmitRegistersTheJobIdentifierFirstSoTheSystemDoesNotAbort() {
        let scheduler = SystemLikeScheduler()
        let bridge = ContinuedProcessingBridge(scheduler: scheduler)
        bridge.register()
        bridge.submit(jobID: "job-1", title: "Book")
        let identifier = SystemConversionBackgroundPlatform.continuedIdentifierPrefix + "job-1"
        XCTAssertEqual(scheduler.violations, [], "A submit without a registered handler aborts the app.")
        XCTAssertEqual(scheduler.submitted, [identifier])
        XCTAssertNil(bridge.unavailableReason)
    }

    func testRefusedRegistrationSkipsSubmitAndReportsWhyContinuationIsUnavailable() {
        final class Refusing: ContinuedProcessingScheduling {
            var submits = 0
            func register(identifier: String, handler: @escaping @Sendable (BGTask) -> Void) -> Bool { false }
            func submit(identifier: String, title: String, subtitle: String) throws { submits += 1 }
        }
        let scheduler = Refusing()
        let bridge = ContinuedProcessingBridge(scheduler: scheduler)
        bridge.submit(jobID: "job-2", title: "Book")
        XCTAssertEqual(scheduler.submits, 0)
        XCTAssertNotNil(bridge.unavailableReason, "A silent skip would hide that background continuation stopped.")
    }

    func testIdentifierPrefixFollowsTheBundleIdentifierAndIsPermittedInInfoPlist() throws {
        let bundleID = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let prefix = SystemConversionBackgroundPlatform.continuedIdentifierPrefix
        XCTAssertTrue(prefix.hasPrefix(bundleID + "."), "A continued-processing identifier extends the bundle identifier.")
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        XCTAssertTrue(permitted.contains(prefix + "*"), "The concrete identifier must match a permitted wildcard.")
    }
}
#endif
