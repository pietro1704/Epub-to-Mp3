import Foundation
import Darwin

public final class Workflow {
    public let root: URL
    public let options: Options
    public let runID: String
    public private(set) var report: [String: Any] = [:]
    public let directory: URL
    private let runner: CommandRunner
    private let identity: (Int32) -> String
    private let resourceCheck: () throws -> Void
    private let heavyLock: URL
    private let environment: [String: String]
    private let scopeObserver: ([BenchmarkCase]) -> Void
    private let unlockPollSeconds: TimeInterval
    private let sleeper: (TimeInterval) -> Void
    private let notice: (String) -> Void
    private var cases: [BenchmarkCase] = []
    private var timings: [String: Double] = ["deviceWaitSeconds": 0]
    private var staged: String?
    private var testStarted = false
    private var started = ProcessInfo.processInfo.systemUptime

    public init(root: URL, options: Options, runID: String = UUID().uuidString,
                runner: @escaping CommandRunner = HostProcess.run,
                identity: @escaping (Int32) -> String = HostProcess.identity,
                resourceCheck: @escaping () throws -> Void = HostProcess.resourceCheck,
                heavyLock: URL = URL(fileURLWithPath: "/tmp/epub2mp3.heavy-job.lock"),
                environment: [String: String] = ProcessInfo.processInfo.environment,
                scopeObserver: @escaping ([BenchmarkCase]) -> Void = { _ in },
                unlockPollSeconds: TimeInterval = 5,
                sleeper: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
                notice: @escaping (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }) {
        self.root = root; self.options = options; self.runID = runID
        self.runner = runner; self.identity = identity; self.resourceCheck = resourceCheck
        self.heavyLock = heavyLock; self.environment = environment
        self.scopeObserver = scopeObserver
        self.unlockPollSeconds = unlockPollSeconds; self.sleeper = sleeper; self.notice = notice
        directory = options.reportDirectory.appendingPathComponent(runID)
    }

    public func execute() throws -> [String: Any] {
        if options.action == .status { return try DurableJSON.status(options.state, identity: identity) }
        guard UUID(uuidString: runID) != nil else { throw WorkflowError("Invalid run UUID.") }
        let scopeStart = ProcessInfo.processInfo.systemUptime
        if options.action == .benchmark { cases = try BenchmarkCase.validate(options.rawCases, wholeBook: options.wholeBook, runID: runID) }
        if options.action == .benchmark && !options.preview { scopeObserver(cases) }
        timings["scopeValidationSeconds"] = ProcessInfo.processInfo.systemUptime - scopeStart
        if options.preview { return ["status": "preview", "runID": runID, "wholeBook": options.wholeBook, "cases": cases.map(\.report)] }
        // All mutations, including disk guard and device preparation, are inside both leases. The heavy lease is
        // taken only after the device is unlocked: a locked iPhone must not freeze every other native job.
        var heavy: FileLease?
        defer { withExtendedLifetime(heavy) {} }
        // Without a lease wait, a busy lease still refuses at once, before any device query or file is written.
        if heavyLeaseWaitSeconds == 0 { _ = try FileLease(heavyLock) }
        try FileManager.default.createDirectory(at: options.reportDirectory, withIntermediateDirectories: true)
        let lease = try FileLease(options.reportDirectory.appendingPathComponent("workflow.lock"))
        defer { withExtendedLifetime(lease) {} }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let owner = getpid()
        let ownerIdentity = identity(owner)
        guard !ownerIdentity.isEmpty else { throw WorkflowError("Cannot persist workflow owner start time.") }
        report = ["schemaVersion": 1, "runID": runID, "status": "preflight", "device": options.device,
                  "startedAtUnix": Date().timeIntervalSince1970, "processPid": owner,
                  "processIdentity": ownerIdentity, "cases": cases.map(\.report),
                  "reportPath": directory.appendingPathComponent("report.json").path,
                  "cacheReuse": ["build": options.skipBuild ? "reused" : "incremental", "audio": false, "parsedText": "not_measured"],
                  "nextAction": "Check device readiness."]
        try checkpoint()
        var primary: Error?
        do {
            try resourceCheck()
            try perform(takeHeavyLease: { heavy = try self.acquireHeavyLease() }, releaseHeavyLease: { heavy = nil })
        } catch {
            primary = error
            report["error"] = String(describing: error)
            if report["status"] as? String != "blocked" { report["status"] = "failed" }
            report["nextAction"] = "Inspect persisted logs/xcresult; retry only explicitly after changed evidence."
        }
        if options.action == .test && testStarted {
            do {
                try stopTestApp()
                report["appCleanupVerified"] = true
            } catch {
                report["appCleanupVerified"] = false
                report["appCleanupError"] = String(describing: error)
                report["status"] = "failed"
                if primary == nil { primary = error; report["error"] = String(describing: error) }
            }
        }
        if staged != nil {
            do {
                try cleanupStagedInputs()
            } catch {
                report["cleanupError"] = String(describing: error)
                report["status"] = "failed"
                if primary == nil { primary = error; report["error"] = String(describing: error) }
            }
        }
        report.removeValue(forKey: "childPid")
        report["finishedAtUnix"] = Date().timeIntervalSince1970
        try checkpoint()
        if let primary { throw primary }
        return report
    }

    private func checkpoint() throws {
        timings["totalSeconds"] = ProcessInfo.processInfo.systemUptime - started
        var measured = timings.mapValues { $0 as Any }
        for key in ["preflightSeconds", "buildSeconds", "transferSeconds", "testWallSeconds", "collectionSeconds", "synthesisSeconds", "verificationSeconds"] where measured[key] == nil {
            measured[key] = NSNull()
        }
        report["timings"] = measured
        report["timingNotes"] = "Synthesis and verification overlap testWall; null intervals were not measured. Parsed-text cache reuse is not measured."
        try DurableJSON.write(report, to: directory.appendingPathComponent("report.json"))
        try DurableJSON.write(report, to: options.state)
    }

    @discardableResult
    private func command(_ arguments: [String], _ phase: String, timeout: TimeInterval = 60,
                         check: Bool = true, environment extra: [String: String] = [:]) throws -> CommandResult {
        let start = ProcessInfo.processInfo.systemUptime
        report["phase"] = phase
        let log = directory.appendingPathComponent("\(phase).log")
        report["logPath"] = log.path
        try checkpoint()
        let request = Command(arguments: arguments, environment: extra, directory: root, log: log, timeout: timeout, phase: phase)
        do {
            let result = try runner(request) { pid in
                if phase == "testWall", pid != nil { self.testStarted = true }
                if let pid { self.report["childPid"] = pid } else { self.report.removeValue(forKey: "childPid") }
                try self.checkpoint()
            }
            timings["\(phase)Seconds"] = ProcessInfo.processInfo.systemUptime - start
            report.removeValue(forKey: "childPid")
            try checkpoint()
            if check && result.code != 0 { throw WorkflowError("\(phase) failed (\(result.code)); inspect \(log.path).") }
            return result
        } catch {
            timings["\(phase)Seconds"] = ProcessInfo.processInfo.systemUptime - start
            report.removeValue(forKey: "childPid")
            try? checkpoint()
            throw error
        }
    }

    private func deviceJSON(_ operation: [String], _ phase: String) throws -> [String: Any] {
        let path = directory.appendingPathComponent("\(phase).json")
        try command(["xcrun", "devicectl", "device"] + operation + ["--device", options.device, "--timeout", "30", "--json-output", path.path], phase)
        let envelope = try DurableJSON.read(path)
        guard (envelope["info"] as? [String: Any])?["outcome"] as? String == "success",
              let result = envelope["result"] as? [String: Any] else { throw WorkflowError("Device query failed: \(phase)") }
        return result
    }

    private let foregroundPollSeconds: TimeInterval = 30
    /// Automation resumes only after this long without the owner's input.
    private let ownerQuietSeconds: TimeInterval = 30

    /// How long a locked or busy device is waited for before the run is `blocked`.
    static let defaultUnlockWaitSeconds: TimeInterval = 1800

    private var unlockWaitSeconds: TimeInterval {
        environment["DEVICE_UNLOCK_WAIT_SECONDS"].flatMap(TimeInterval.init).map { max(0, $0) }
            ?? Self.defaultUnlockWaitSeconds
    }

    /// A locked device does not abort the run: it is polled every few seconds, one
    /// `WAITING_FOR_UNLOCK` line is emitted, the report says `waiting_for_unlock`, and
    /// the run continues as soon as the device unlocks. Only the timeout marks `blocked`.
    private func readiness(_ phase: String) throws {
        var lock = try deviceJSON(["info", "lockState"], phase)
        guard lock["passcodeRequired"] as? Bool != false else { return }
        let previousStatus = report["status"] as? String ?? "preflight"
        let previousNextAction = report["nextAction"] as? String
        let since = Date()
        let waitStart = ProcessInfo.processInfo.systemUptime
        var slept: TimeInterval = 0
        // Real elapsed time, or the requested sleeps when a test replaces the sleeper.
        func waitedSeconds() -> TimeInterval { max(ProcessInfo.processInfo.systemUptime - waitStart, slept) }
        let sinceUTC = ISO8601DateFormatter().string(from: since)
        report["status"] = "waiting_for_unlock"
        report["waitingForUnlockSince"] = sinceUTC
        report["nextAction"] = "Unlock the paired iPhone; the run continues by itself (waits up to \(Int(unlockWaitSeconds)) s)."
        try checkpoint()
        notice("WAITING_FOR_UNLOCK device=\(options.device) since=\(sinceUTC)")
        // Unlocking is the owner's own input: go on only after the phone stayed unlocked for the quiet period.
        var quiet: TimeInterval = 0
        while true {
            let locked = lock["passcodeRequired"] as? Bool != false
            if !locked, quiet >= ownerQuietSeconds { break }
            let nap: TimeInterval
            if locked {
                quiet = 0
                let waited = waitedSeconds()
                guard waited < unlockWaitSeconds else {
                    timings["deviceWaitSeconds", default: 0] += waited
                    report["status"] = "blocked"
                    report["nextAction"] = "Unlock the paired iPhone and explicitly retry."
                    throw WorkflowError("The paired iPhone stayed locked for \(Int(waited)) s; unlock it and explicitly retry.")
                }
                nap = min(unlockPollSeconds, unlockWaitSeconds - waited)
            } else {
                nap = min(unlockPollSeconds, ownerQuietSeconds - quiet)
                quiet += nap
            }
            sleeper(nap); slept += nap
            // One query that times out must not end a long wait; the deadline and an interruption still do.
            do { lock = try deviceJSON(["info", "lockState"], phase) } catch {
                if HostInterruption.interrupted { throw error }
            }
        }
        timings["deviceWaitSeconds", default: 0] += waitedSeconds()
        report["status"] = previousStatus
        report["nextAction"] = previousNextAction
        report["unlockedAfterWaitingSince"] = sinceUTC
        try checkpoint()
    }

    /// The heavy lease is requested after the unlock wait. Another native job may be running by then, so it is waited for
    /// up to `EPUB_NATIVE_WAIT_SECONDS` (default 0: refuse at once, as before).
    private var heavyLeaseWaitSeconds: TimeInterval {
        environment["EPUB_NATIVE_WAIT_SECONDS"].flatMap(TimeInterval.init).map { max(0, $0) } ?? 0
    }

    private func acquireHeavyLease() throws -> FileLease {
        let limit = heavyLeaseWaitSeconds
        let start = ProcessInfo.processInfo.systemUptime
        var slept: TimeInterval = 0
        var announced = false
        while true {
            do { return try FileLease(heavyLock) } catch {
                let waited = max(ProcessInfo.processInfo.systemUptime - start, slept)
                guard waited < limit else { throw error }
                if !announced { notice("WAITING_FOR_LEASE device=\(options.device)"); announced = true }
                let nap = min(unlockPollSeconds, limit - waited)
                sleeper(nap); slept += nap
            }
        }
    }

    private func perform(takeHeavyLease: () throws -> Void, releaseHeavyLease: () -> Void) throws {
        let preflightStart = ProcessInfo.processInfo.systemUptime
        defer { timings["preflightSeconds"] = timings["preflightSeconds"] ?? ProcessInfo.processInfo.systemUptime - preflightStart }
        // Read-only: waiting for the unlock only queries the device, so it holds no heavy lease.
        try readiness("lockState")
        try takeHeavyLease()
        let details = try deviceJSON(["info", "details"], "details")
        guard let udid = Evidence.find(details, key: "udid") as? String, !udid.isEmpty,
              Evidence.find(details, key: "developerModeStatus") as? String == "enabled" else {
            throw WorkflowError("Device needs a hardware UDID and enabled Developer Mode.")
        }
        report["xcodeDeviceID"] = udid
        timings["preflightSeconds"] = ProcessInfo.processInfo.systemUptime - preflightStart
        if options.action == .preflight {
            report["status"] = "ready"; report["nextAction"] = "Device is ready for an explicit test command."
            return
        }
        let benchmark = options.action == .benchmark
        let project = root.appendingPathComponent("ios/EpubToMp3")
        let derivedData = URL(fileURLWithPath: environment["IOS_DERIVED_DATA_PATH"]
            ?? environment["APPLE_DERIVED_DATA_PATH"] ?? project.appendingPathComponent(".build").path)
        let products = derivedData.appendingPathComponent("Build/Products")
        let app = products.appendingPathComponent("Debug-iphoneos/EpubToMp3.app")
        let scheme = benchmark ? "EpubToMp3-IntegrationTests" : "EpubToMp3"
        let destination = ["-destination", "platform=iOS,id=\(udid)", "-parallel-testing-enabled", "NO"]
        let common = ["xcodebuild", "-quiet", "-jobs", "1", "-project", project.appendingPathComponent("EpubToMp3.xcodeproj").path,
                      "-scheme", scheme, "-derivedDataPath", derivedData.path] + destination
        let selected = options.action == .test ? options.testFilters : (environment["IOS_TESTS"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let filters = selected.filter { !$0.isEmpty }.map { "-only-testing:\($0)" }
        report["status"] = "preparing"
        if !options.skipBuild {
            let buildStart = ProcessInfo.processInfo.systemUptime
            report["status"] = "building"
            try command(["xcodegen", "generate", "--spec", project.appendingPathComponent("project.yml").path, "--project", project.path], "projectGeneration")
            try command(["bash", root.appendingPathComponent("scripts/verify_converter_ffi_ios.sh").path], "rustArtifactVerification")
            try command(common + filters + ["build-for-testing"], "build", timeout: 1800)
            timings["buildSeconds"] = ProcessInfo.processInfo.systemUptime - buildStart
        } else { timings["buildSeconds"] = 0 }
        try command(["codesign", "--verify", "--deep", "--strict", app.path], "signing")
        let signing = try command(["codesign", "-dv", "--verbose=2", app.path], "signingIdentity")
        try Evidence.verifyHost(app, identity: signing.output)
        let profile = try command(["security", "cms", "-D", "-i", app.appendingPathComponent("embedded.mobileprovision").path], "provisioning")
        try Evidence.verifyProfile(Data(profile.output.utf8), udid: udid)
        try command(["bash", root.appendingPathComponent("scripts/verify_converter_ffi_ios.sh").path], "embeddedRustVerification",
                    environment: ["CONVERTER_FFI_IOS_ARTIFACT": app.appendingPathComponent("Frameworks/libconverter_ffi.dylib").path])
        var testCommand = common + filters + ["test-without-building"]
        if benchmark {
            let candidates = try FileManager.default.contentsOfDirectory(at: products, includingPropertiesForKeys: [.contentModificationDateKey])
                .filter { $0.lastPathComponent.hasPrefix(scheme + "_") && $0.pathExtension == "xctestrun" }
            guard let original = candidates.sorted(by: {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }).first else { throw WorkflowError("No compatible benchmark xctestrun; explicitly retry without --skip-build.") }
            guard let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: original), format: nil) as? [String: Any] else {
                throw WorkflowError("Invalid xctestrun plist.")
            }
            let spec: [String: Any] = ["schemaVersion": 2, "inputBase": BenchmarkCase.inputBase, "runID": runID, "wholeBook": options.wholeBook, "cases": cases.map(\.specification)]
            let configured = try Evidence.configure(plist, products: products, spec: spec)
            guard let configurations = configured["TestConfigurations"] as? [[String: Any]],
                  let targets = configurations.first?["TestTargets"] as? [[String: Any]],
                  let host = targets.first?["TestHostPath"] as? String,
                  URL(fileURLWithPath: host).standardizedFileURL.resolvingSymlinksInPath() == app.standardizedFileURL.resolvingSymlinksInPath() else {
                throw WorkflowError("xctestrun TestHostPath must be the verified built app.")
            }
            let isolated = directory.appendingPathComponent("benchmark.xctestrun")
            try PropertyListSerialization.data(fromPropertyList: configured, format: .xml, options: 0).write(to: isolated, options: .atomic)
            testCommand = ["xcodebuild", "-quiet", "test-without-building", "-xctestrun", isolated.path] + destination + filters
        }
        // Like Xcode: the build never depends on the phone, and the launch waits until the app can come to the front.
        // devicectl does not say which app is in front, so a launch that never reached the app is what tells.
        let foregroundStart = ProcessInfo.processInfo.systemUptime
        var slept: TimeInterval = 0
        var attempt = 1
        let resultBundle = directory.appendingPathComponent("tests.xcresult")
        var test: CommandResult
        while true {
            try readiness("readinessBeforeTest")
            let processes = try deviceJSON(["info", "processes"], "processes")
            for process in processes["runningProcesses"] as? [[String: Any]] ?? [] {
                guard let executable = process["executable"] as? String, executable.hasSuffix("/EpubToMp3.app/EpubToMp3") else { continue }
                guard let pid = Evidence.integer(process["processIdentifier"]), pid > 0 else { throw WorkflowError("Cannot resolve previous app PID.") }
                try command(["xcrun", "devicectl", "device", "process", "terminate", "--device", options.device, "--pid", String(pid)], "terminatePreviousApp")
            }
            if benchmark && attempt == 1 {
                try command(["xcrun", "devicectl", "device", "install", "app", "--device", options.device, app.path], "install")
                try stage()
            }
            report["status"] = "testing"
            report["nextAction"] = "Observe the workflow owner; do not restart between child phases."
            let attemptCommand = testCommand + ["-resultBundlePath", resultBundle.path, "-test-timeouts-enabled", "YES",
                "-default-test-execution-time-allowance", String(options.timeout), "-maximum-test-execution-time-allowance", String(options.timeout)]
            let neverRan: Bool
            do {
                test = try command(attemptCommand, "testWall", timeout: TimeInterval(options.timeout + 120), check: false)
                neverRan = test.code != 0 && Evidence.neverReachedForeground(test.output)
            } catch {
                // The phone locked after the check: xcodebuild waits for the unlock until this timeout ends it.
                let log = (try? String(contentsOf: directory.appendingPathComponent("testWall.log"), encoding: .utf8)) ?? ""
                guard !HostInterruption.interrupted, Evidence.waitedForUnlockWithoutRunning(log) else { throw error }
                test = CommandResult(code: 1, output: log)
                neverRan = true
            }
            guard neverRan else { break }
            // The bundle of a launch that stayed behind another app may hold a recording of that app.
            if FileManager.default.fileExists(atPath: resultBundle.path) { try FileManager.default.removeItem(at: resultBundle) }
            let waited = max(ProcessInfo.processInfo.systemUptime - foregroundStart, slept)
            guard waited < unlockWaitSeconds else {
                report["status"] = "blocked"
                report["nextAction"] = "Leave the unlocked iPhone free for the app and explicitly retry."
                throw WorkflowError("The app could not come to the front for \(Int(waited)) s; free the iPhone and explicitly retry.")
            }
            report["status"] = "waiting_for_foreground"
            report["nextAction"] = "Leave the iPhone free; the run launches again by itself (waits up to \(Int(unlockWaitSeconds)) s)."
            try checkpoint()
            if attempt == 1 { notice("WAITING_FOR_FOREGROUND device=\(options.device)") }
            let nap = min(foregroundPollSeconds, unlockWaitSeconds - waited)
            releaseHeavyLease()
            sleeper(nap); slept += nap
            timings["deviceWaitSeconds", default: 0] += nap
            try takeHeavyLease()
            attempt += 1
        }
         report["status"] = "collecting"
        // Collect evidence even when xcodebuild fails, preserving native conversion diagnostics.
        let queryBundle = directory.appendingPathComponent("tests-query-copy.xcresult")
        try FileManager.default.copyItem(at: resultBundle, to: queryBundle)
        report["originalResultBundle"] = resultBundle.path
        report["queryResultBundle"] = queryBundle.path
        if benchmark { try collect(queryBundle) }
        let summaryResult = try? command(xcresultCommand(queryBundle,
            ["get", "test-results", "summary"]), "testSummary", check: false)
        let summary = summaryResult.flatMap { try? JSONSerialization.jsonObject(with: Data($0.output.utf8)) as? [String: Any] }
        if let summary { report["testSummary"] = summary }
        if benchmark, let native = report["nativeEvidence"] as? [String: Any], native["status"] as? String != "passed" {
            throw WorkflowError("Native benchmark failed: \(Evidence.failure(native))")
        }
        guard summaryResult?.code == 0, let summary else {
            throw WorkflowError("Missing/invalid xcresult summary; inspect testSummary.log and testWall.log.")
        }
        try Evidence.verifySummary(summary, benchmark: benchmark)
        if options.action == .test {
            guard Evidence.integer(summary["passedTests"]) == options.expectedTestCount,
                  Evidence.integer(summary["skippedTests"]) == 0 else {
                throw WorkflowError("Focused device tests require exactly \(options.expectedTestCount) passing tests and zero skips.")
            }
        }
        guard test.code == 0 else { throw WorkflowError("xcodebuild failed (\(test.code)); inspect testWall.log.") }
        if benchmark {
            guard let native = report["nativeEvidence"] as? [String: Any] else { throw WorkflowError("Native report missing from device and attachments.") }
            timings.merge(try Evidence.verifyNative(native, runID: runID, cases: cases)) { _, new in new }
        }
        report["status"] = "passed"
        report["nextAction"] = "Inspect report.json; no further polling needed."
    }

    private func testAppProcesses(_ phase: String) throws -> [(pid: Int, executable: String)] {
        let response = try deviceJSON(["info", "processes"], phase)
        guard let rows = response["runningProcesses"] as? [[String: Any]] else {
            throw WorkflowError("Cannot verify app shutdown: invalid device process inventory.")
        }
        let matches = try rows.compactMap { row -> (pid: Int, executable: String)? in
            guard let executable = row["executable"] as? String else {
                throw WorkflowError("Cannot identify a device process executable.")
            }
            guard executable.hasSuffix("/EpubToMp3.app/EpubToMp3") else { return nil }
            guard let pid = Evidence.integer(row["processIdentifier"]), pid > 0 else {
                throw WorkflowError("Cannot identify the test app PID.")
            }
            return (pid, executable)
        }
        guard matches.count <= 1 else { throw WorkflowError("Ambiguous test app process identity; refusing termination.") }
        return matches
    }

    private func stopTestApp() throws {
        let initial = try testAppProcesses("appCleanupInspection")
        if let app = initial.first {
            let current = try testAppProcesses("appCleanupRevalidation")
            if let candidate = current.first {
                guard candidate.pid == app.pid, candidate.executable == app.executable else {
                    throw WorkflowError("Test app process identity changed; refusing termination.")
                }
                try command(["xcrun", "devicectl", "device", "process", "terminate", "--device", options.device,
                             "--pid", String(app.pid)], "appCleanupTermination")
            }
        }
        guard try testAppProcesses("appCleanupVerification").isEmpty else {
            throw WorkflowError("Test app is still running after cleanup.")
        }
    }

    private var container: [String] { ["--domain-type", "appDataContainer", "--domain-identifier", Evidence.appID] }

    private func stage() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("epub-device-inputs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temporary) }
        for (index, selection) in cases.enumerated() {
            try FileManager.default.copyItem(at: selection.source, to: temporary.appendingPathComponent("book-\(index).epub"))
        }
        let copies = try BenchmarkCase.validate(cases.enumerated().map { index, selection in
            [temporary.appendingPathComponent("book-\(index).epub").path, String(selection.start), String(selection.end)]
        }, wholeBook: options.wholeBook, runID: runID)
        guard zip(cases, copies).allSatisfy({ pair in pair.0.digest == pair.1.digest }) else {
            throw WorkflowError("Input changed after scope validation; no staged copies were transferred.")
        }
        // Persist before transfer, which may partially write then fail.
        staged = BenchmarkCase.stagedPath(runID: runID)
        report["stagedInputs"] = staged
        try checkpoint()
        try command(["xcrun", "devicectl", "device", "copy", "to", "--device", options.device] + container + ["--source", temporary.path, "--destination", staged!], "transfer")
    }

    private func collect(_ resultBundle: URL) throws {
        let start = ProcessInfo.processInfo.systemUptime
        defer { timings["collectionSeconds"] = ProcessInfo.processInfo.systemUptime - start }
        let native = directory.appendingPathComponent("native-report.json")
        let result = try? command(["xcrun", "devicectl", "device", "copy", "from", "--device", options.device] + container +
                                 ["--source", BenchmarkCase.reportPath(runID: runID), "--destination", native.path], "nativeCollection", check: false)
        var evidence = result?.code == 0 ? try? DurableJSON.read(native) : nil
        if evidence?["runID"] as? String != runID { evidence = nil }
        if evidence == nil {
            let attachments = directory.appendingPathComponent("attachments")
            _ = try? command(xcresultCommand(resultBundle, ["export", "attachments"], extra: ["--output-path", attachments.path]), "attachmentExport", check: false)
            evidence = Evidence.attachment(attachments, runID: runID)
            if let evidence { try DurableJSON.write(evidence, to: native) }
        }
        if let evidence { report["nativeEvidence"] = evidence }
        try checkpoint()
    }

    private func xcresultCommand(_ bundle: URL, _ operation: [String], extra: [String] = []) -> [String] {
        ["mise", "exec", "--", "ruby", root.appendingPathComponent("scripts/xcresult_job.rb").path,
         bundle.path, "--", "xcrun", "xcresulttool"] + operation + ["--path", bundle.path] + extra
    }

    private func cleanupStagedInputs() throws {
        guard let staged else { return }
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("epub-device-cleanup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: empty) }
        let result = try command(["xcrun", "devicectl", "device", "copy", "to", "--device", options.device] + container +
                                 ["--source", empty.path, "--destination", staged, "--remove-existing-content", "true"], "inputCleanup", check: false)
        var retained = true
        var emptied = result.code == 0
        if !emptied {
            do {
                let parent = try deviceJSON(["info", "files"] + container + ["--subdirectory", "tmp/EpubToMp3/DeviceTestInputs"], "inputCleanupVerification")
                guard let files = parent["files"] as? [[String: Any]] else { throw WorkflowError("Cannot verify cleanup namespace.") }
                retained = files.contains { $0["name"] as? String == runID }
            } catch {
                // The OS may already have removed the entire temporary namespace.
                // A failed lookup is not proof: require a successful recursive root listing.
                let root = try deviceJSON(["info", "files"] + container + ["--subdirectory", "."], "inputCleanupRootVerification")
                guard let files = root["files"] as? [[String: Any]],
                      files.allSatisfy({ $0["name"] is String }) else {
                    throw WorkflowError("Cannot verify cleanup container root.")
                }
                retained = files.contains {
                    guard let name = $0["name"] as? String else { return true }
                    return name == staged || name.hasPrefix(staged + "/")
                }
                guard !retained else { throw WorkflowError("Staged run remains after failed namespace lookup.") }
            }
            if !retained { emptied = true }
            else {
                let contents = try deviceJSON(["info", "files"] + container + ["--subdirectory", staged], "inputCleanupContents")
                guard let files = contents["files"] as? [[String: Any]] else { throw WorkflowError("Cannot verify staging contents.") }
                emptied = files.isEmpty
            }
        }
        report["cleanup"] = ["stagedInputsEmptied": emptied, "serviceDirectoryRetained": retained ? staged as Any : NSNull()]
        guard emptied else { throw WorkflowError("Cleanup failed; inspect inputCleanup.log before explicit retry.") }
    }
}
