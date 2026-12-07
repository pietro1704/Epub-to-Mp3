import Foundation
#if os(iOS)
import UIKit
import BackgroundTasks
#endif

/// Where a conversion job came from. Only a manual conversion (the Converter) shows system progress UI:
/// reader streaming is listening, and the player already owns that surface.
enum ConversionJobOrigin: Sendable, Equatable {
    case manual
    case readerStreaming

    var presentsSystemProgress: Bool { self == .manual }
}

/// What the operating system offers to keep a conversion running while the app is not in front.
@MainActor
protocol ConversionBackgroundPlatform: AnyObject {
    /// Opens a grace window. `onExpire` runs when the system takes the window back.
    func beginWindow(onExpire: @escaping @MainActor () -> Void) -> Int?
    func endWindow(_ token: Int)
    /// A conversion started: ask for extended processing time where the platform has it (iOS 26 and later).
    func jobStarted(jobID: String, title: String)
    func jobProgress(jobID: String, fraction: Double?, detail: String?)
    func jobFinished(jobID: String, success: Bool)
}

/// Keeps every running conversion alive when the app leaves the foreground.
///
/// A background conversion is never cancelled by the system's policies (background, suspension, an expired
/// grace window, memory pressure): only an explicit user action cancels it. When a grace window expires this
/// type ends the window and does nothing else. The process is then suspended, the Rust job stays where it
/// stopped and continues when the app returns to the foreground; if the system ends the process,
/// `InterruptedConversionResumer` continues from the verified chapter checkpoint at the next launch.
@MainActor
final class ConversionBackgroundContinuation {
    static let shared = ConversionBackgroundContinuation(platform: SystemConversionBackgroundPlatform())

    private let platform: ConversionBackgroundPlatform
    private(set) var activeJobs: Set<String> = []
    /// Jobs whose progress the system UI shows; reader streaming jobs are tracked for the window only.
    private var presentedJobs: Set<String> = []
    private var windowToken: Int?
    /// True after the system took the window back; cleared when the app is active again.
    private(set) var windowLapsed = false

    init(platform: ConversionBackgroundPlatform) { self.platform = platform }

    var hasOpenWindow: Bool { windowToken != nil }

    func jobStarted(jobID: String, title: String, origin: ConversionJobOrigin = .manual) {
        activeJobs.insert(jobID)
        if origin.presentsSystemProgress {
            presentedJobs.insert(jobID)
            platform.jobStarted(jobID: jobID, title: title)
        }
        openWindowIfNeeded()
    }

    func jobProgress(jobID: String, fraction: Double?, detail: String? = nil) {
        guard presentedJobs.contains(jobID) else { return }
        platform.jobProgress(jobID: jobID, fraction: fraction, detail: detail)
    }

    func jobFinished(jobID: String, success: Bool) {
        guard activeJobs.remove(jobID) != nil else { return }
        if presentedJobs.remove(jobID) != nil { platform.jobFinished(jobID: jobID, success: success) }
        guard activeJobs.isEmpty, let token = windowToken else { return }
        windowToken = nil
        platform.endWindow(token)
    }

    /// The app is in front again: a window the system took back can be requested once more.
    func appBecameActive() {
        windowLapsed = false
        openWindowIfNeeded()
    }

    private func openWindowIfNeeded() {
        guard !activeJobs.isEmpty, windowToken == nil, !windowLapsed else { return }
        windowToken = platform.beginWindow { [weak self] in self?.windowExpired() }
    }

    /// The system's deadline. The window must be ended or the system terminates the app; the conversion is not touched.
    private func windowExpired() {
        guard let token = windowToken else { return }
        windowToken = nil
        windowLapsed = true
        platform.endWindow(token)
    }
}

#if os(iOS)
/// iOS adapter: a background-task grace window plus, on iOS 26, a continued processing task that lets the
/// conversion run in the background with the system progress UI.
@MainActor
final class SystemConversionBackgroundPlatform: ConversionBackgroundPlatform {
    /// Wildcard declared in `BGTaskSchedulerPermittedIdentifiers`; one concrete identifier per job.
    static let continuedIdentifierPrefix = "com.pietrocode.epubtomp3.conversion."

    private var continuedTasks: [String: AnyObject] = [:]

    func beginWindow(onExpire: @escaping @MainActor () -> Void) -> Int? {
        let id = UIApplication.shared.beginBackgroundTask(withName: "Conversion") {
            Task { @MainActor in onExpire() }
        }
        return id == .invalid ? nil : id.rawValue
    }

    func endWindow(_ token: Int) {
        UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: token))
    }

    func jobStarted(jobID: String, title: String) {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *), UIApplication.shared.applicationState == .active else { return }
        ContinuedProcessingBridge.shared.submit(jobID: jobID, title: title)
        #endif
    }

    func jobProgress(jobID: String, fraction: Double?, detail: String?) {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *) else { return }
        ContinuedProcessingBridge.shared.update(jobID: jobID, fraction: fraction, detail: detail)
        #endif
    }

    func jobFinished(jobID: String, success: Bool) {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *) else { return }
        ContinuedProcessingBridge.shared.finish(jobID: jobID, success: success)
        #endif
    }

    /// Registers the continued processing launch handler. Called once, from launch.
    static func registerLaunchHandlers() {
        #if compiler(>=6.2)
        guard #available(iOS 26.0, *) else { return }
        ContinuedProcessingBridge.shared.register()
        #endif
    }
}

// BGContinuedProcessingTask needs the iOS 26 SDK; the iOS 15 Simulator CI builds with Xcode 16.
#if compiler(>=6.2)
/// The BackgroundTasks calls the bridge needs, so a test can stand in for the system scheduler.
@available(iOS 26.0, *)
@MainActor
protocol ContinuedProcessingScheduling: AnyObject {
    /// True when the system accepted the launch handler for this identifier.
    func register(identifier: String, handler: @escaping @Sendable (BGTask) -> Void) -> Bool
    func submit(identifier: String, title: String, subtitle: String) throws
}

@available(iOS 26.0, *)
@MainActor
private final class SystemContinuedProcessingScheduler: ContinuedProcessingScheduling {
    func register(identifier: String, handler: @escaping @Sendable (BGTask) -> Void) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil, launchHandler: handler)
    }

    func submit(identifier: String, title: String, subtitle: String) throws {
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .queue
        try BGTaskScheduler.shared.submit(request)
    }
}

@available(iOS 26.0, *)
@MainActor
final class ContinuedProcessingBridge {
    static let shared = ContinuedProcessingBridge(scheduler: SystemContinuedProcessingScheduler())

    private let scheduler: ContinuedProcessingScheduling
    private var tasks: [String: BGContinuedProcessingTask] = [:]
    private var fractions: [String: Double] = [:]
    private var submitted: Set<String> = []
    private var registeredJobs: Set<String> = []
    /// Why continued processing stopped being available, for diagnostics; nil while it works.
    private(set) var unavailableReason: String?

    init(scheduler: ContinuedProcessingScheduling) {
        self.scheduler = scheduler
    }

    private func launchHandler(_ task: BGTask) {
        guard let task = task as? BGContinuedProcessingTask else { return }
        Task { @MainActor in ContinuedProcessingBridge.shared.attach(task) }
    }

    /// Called from launch. The system accepts a launch handler for a concrete identifier under the permitted
    /// wildcard, but on iOS 27 refuses the literal wildcard; that case is logged and each job registers its own
    /// identifier when it is submitted.
    func register() {
        let wildcard = SystemConversionBackgroundPlatform.continuedIdentifierPrefix + "*"
        let accepted = scheduler.register(identifier: wildcard) { [weak self] task in
            Task { @MainActor in self?.launchHandler(task) }
        }
        if !accepted {
            NSLog("[Conversion] the system refused the wildcard launch handler %@; jobs register their own identifier", wildcard)
        }
    }

    func submit(jobID: String, title: String) {
        let identifier = SystemConversionBackgroundPlatform.continuedIdentifierPrefix + jobID
        // BackgroundTasks aborts the process (an uncatchable assertion) when a request is submitted without a
        // launch handler registered for its identifier, so submission never happens before registration.
        if !registeredJobs.contains(jobID) {
            let accepted = scheduler.register(identifier: identifier) { [weak self] task in
                Task { @MainActor in self?.launchHandler(task) }
            }
            guard accepted else {
                unavailableReason = "the system refused the launch handler for \(identifier)"
                NSLog("[Conversion] continued processing unavailable: %@", unavailableReason ?? "")
                return
            }
            registeredJobs.insert(jobID)
        }
        submitted.insert(jobID)
        do {
            try scheduler.submit(identifier: identifier, title: title, subtitle: L10n.string("liveActivity.converting"))
            unavailableReason = nil
            NSLog("[Conversion] continued processing submitted %@", identifier)
        } catch {
            unavailableReason = error.localizedDescription
            NSLog("[Conversion] continued processing unavailable: %@", error.localizedDescription)
        }
    }

    func attach(_ task: BGContinuedProcessingTask) {
        let identifier = task.identifier
        let jobID = String(identifier.dropFirst(SystemConversionBackgroundPlatform.continuedIdentifierPrefix.count))
        // The conversion already ended: nothing to continue, release the system task at once.
        guard submitted.contains(jobID) else { task.setTaskCompleted(success: true); return }
        task.progress.totalUnitCount = 1000
        task.progress.completedUnitCount = Int64((fractions[jobID] ?? 0) * 1000)
        // Expiry is the system's call, never a cancellation: the conversion keeps its checkpoint, suspends with
        // the process and continues when the app is active again or at the next launch.
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                self?.tasks[jobID] = nil
                task.setTaskCompleted(success: false)
            }
        }
        tasks[jobID] = task
        NSLog("[Conversion] continued processing attached %@", identifier)
    }

    func update(jobID: String, fraction: Double?, detail: String?) {
        if let fraction { fractions[jobID] = min(1, max(0, fraction)) }
        guard let task = tasks[jobID] else { return }
        task.progress.completedUnitCount = Int64((fractions[jobID] ?? 0) * 1000)
        if let detail { task.updateTitle(task.title, subtitle: detail) }
    }

    func finish(jobID: String, success: Bool) {
        fractions[jobID] = nil
        submitted.remove(jobID)
        guard let task = tasks.removeValue(forKey: jobID) else { return }
        task.setTaskCompleted(success: success)
    }
}
#endif
#else
/// macOS adapter: App Nap and sudden termination must not freeze or end a running conversion.
@MainActor
final class SystemConversionBackgroundPlatform: ConversionBackgroundPlatform {
    private var activities: [Int: NSObjectProtocol] = [:]
    private var next = 0

    func beginWindow(onExpire: @escaping @MainActor () -> Void) -> Int? {
        next += 1
        activities[next] = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .suddenTerminationDisabled, .automaticTerminationDisabled],
            reason: "Audiobook conversion")
        return next
    }

    func endWindow(_ token: Int) {
        if let activity = activities.removeValue(forKey: token) { ProcessInfo.processInfo.endActivity(activity) }
    }

    func jobStarted(jobID: String, title: String) {}
    func jobProgress(jobID: String, fraction: Double?, detail: String?) {}
    func jobFinished(jobID: String, success: Bool) {}
}
#endif
