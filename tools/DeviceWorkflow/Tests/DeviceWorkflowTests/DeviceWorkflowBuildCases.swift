import XCTest
import Foundation
import Darwin
@testable import DeviceWorkflow

extension DeviceWorkflowTests {
    func testSigningRejectsAdHocWrongIDAndMissingProfile() throws {
        let app = try appFixture()
        XCTAssertThrowsError(try Evidence.verifyHost(app, identity: "Signature=adhoc"))
        try Evidence.verifyHost(app, identity: "Authority=Apple Development: Fixture")
        try FileManager.default.removeItem(at: app.appendingPathComponent("embedded.mobileprovision"))
        XCTAssertThrowsError(try Evidence.verifyHost(app, identity: "Authority=Apple Distribution: Fixture"))
        try Data("profile".utf8).write(to: app.appendingPathComponent("embedded.mobileprovision"))
        let wrong = ["CFBundleIdentifier": "other.app", "CFBundleExecutable": "EpubToMp3"]
        try PropertyListSerialization.data(fromPropertyList: wrong, format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        XCTAssertThrowsError(try Evidence.verifyHost(app, identity: "Authority=Apple Development: Fixture"))
    }

    // Apple tooling is replaced at the command boundary, not by parsing production sources.

    /// DEVICE-WAIT-VIA-XCODEBUILD: no poll and no quiet period; xcodebuild itself waits for the unlock.
    func testLockedDeviceLaunchesAtOnceAndLetsXcodebuildWait() throws {
        _ = try appFixture()
        let heavy = root.appendingPathComponent("heavy.lock")
        let base = fakeRunner(phases: NSMutableArray(), locked: true)
        var naps: [TimeInterval] = []
        var notices: [String] = []
        var launchTimeout: TimeInterval = 0
        var launch: [String] = []
        var build: [String] = []
        var leaseFreeDuringTest = false
        let work = try workflow(["test"], runner: { command, observe in
            if command.phase == "build" { build = command.arguments }
            if command.phase == "testWall" {
                launchTimeout = command.timeout
                launch = command.arguments
                leaseFreeDuringTest = (try? FileLease(heavy)) != nil
            }
            return try base(command, observe)
        }, environment: ["DEVICE_UNLOCK_WAIT_SECONDS": "5000"], sleeper: { naps.append($0) },
           notice: { notices.append($0) })
        XCTAssertEqual(try work.execute()["status"] as? String, "passed")
        XCTAssertEqual(naps, [])
        XCTAssertTrue(build.contains("generic/platform=iOS"), "The build must not need the phone: \(build)")
        // Without it xcodebuild gives up on an unavailable destination long before the owner unlocks.
        XCTAssertEqual(launch.firstIndex(of: "-destination-timeout").map { launch[$0 + 1] }, "5000")
        XCTAssertTrue(launch.contains("platform=iOS,arch=arm64,id=hardware-udid"), "\(launch)")
        XCTAssertGreaterThan(launchTimeout, 5000, "The timeout must cover the wait for the unlock")
        XCTAssertTrue(leaseFreeDuringTest, "A phone that stays locked must not freeze other native jobs")
        XCTAssertEqual(notices.count, 1)
        XCTAssertTrue(notices[0].hasPrefix("WAITING_FOR_UNLOCK device="), notices[0])
    }

    func testZeroWaitKeepsTheImmediateRefusal() throws {
        let phases = NSMutableArray()
        let work = try workflow(["test"], runner: fakeRunner(phases: phases, locked: true),
                                environment: ["DEVICE_UNLOCK_WAIT_SECONDS": "0"])
        XCTAssertThrowsError(try work.execute())
        XCTAssertEqual(phases as? [String], ["lockState"])
        XCTAssertEqual(work.report["status"] as? String, "blocked")
    }

    func testBuildAndGeneralTestShareCacheFiltersAndLock() throws {
        _ = try appFixture()
        let phases = NSMutableArray()
        let work = try workflow(["test"], runner: fakeRunner(phases: phases))
        XCTAssertEqual(try work.execute()["status"] as? String, "passed")
        let executed = phases as? [String] ?? []
        XCTAssertTrue(executed.contains("build"))
        XCTAssertTrue(executed.contains("projectGeneration"))
        XCTAssertFalse(executed.contains("install"))
        XCTAssertFalse(executed.contains("transfer"))
        XCTAssertEqual(work.report["appCleanupVerified"] as? Bool, true)
        XCTAssertEqual(Array(executed.suffix(4)), ["appCleanupInspection", "appCleanupRevalidation", "appCleanupTermination", "appCleanupVerification"])
    }

    func testSharedXcodeDerivedDataSuppliesBuildTestAppAndBenchmarkHost() throws {
        let shared = root.appendingPathComponent("GUI DerivedData")
        try assertDerivedDataWorkflow(selected: shared, environment: ["APPLE_DERIVED_DATA_PATH": shared.path])
    }

    func testExplicitIOSDerivedDataTakesPriorityOverSharedXcodeCache() throws {
        let shared = root.appendingPathComponent("GUI DerivedData")
        let isolated = root.appendingPathComponent("isolated iOS DerivedData")
        // A valid competing cache must not win app or xctestrun discovery.
        _ = try appFixture(derivedData: shared)
        try assertDerivedDataWorkflow(selected: isolated, environment:
            ["APPLE_DERIVED_DATA_PATH": shared.path, "IOS_DERIVED_DATA_PATH": isolated.path])
    }

    func testTestFailureStillVerifiesAppShutdownAndPreservesPrimaryError() throws {
        _ = try appFixture()
        let phases = NSMutableArray()
        let fallback = fakeRunner(phases: phases)
        let work = try workflow(["test"], runner: { command, observe in
            if command.phase == "testWall" {
                _ = try fallback(command, observe)
                throw WorkflowError("original test failure")
            }
            return try fallback(command, observe)
        })
        XCTAssertThrowsError(try work.execute()) { XCTAssertTrue(String(describing: $0).contains("original test failure")) }
        XCTAssertEqual(work.report["appCleanupVerified"] as? Bool, true)
    }
}
