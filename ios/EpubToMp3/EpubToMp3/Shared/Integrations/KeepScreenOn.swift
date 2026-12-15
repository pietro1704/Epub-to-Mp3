import Foundation
#if os(iOS)
import UIKit
#else
import IOKit.pwr_mgt
#endif

/// The "Keep screen on" reader setting. Rust decides; this holds or releases the platform lock.
@MainActor
final class KeepScreenOn {
    static let shared = KeepScreenOn(hold: ScreenWakeLock.set)

    var enabled = false { didSet { update() } }
    var foreground = false { didSet { update() } }
    /// Readers on screen: a replacing reader appears before the old one leaves.
    private var readers: Set<ObjectIdentifier> = []
    private var holding = false
    private let hold: (Bool) -> Void

    init(hold: @escaping (Bool) -> Void) { self.hold = hold }

    func readerAppeared(_ reader: AnyObject) {
        readers.insert(ObjectIdentifier(reader))
        update()
    }

    func readerDisappeared(_ reader: AnyObject) {
        readers.remove(ObjectIdentifier(reader))
        update()
    }

    private func update() {
        let wanted = Self.shouldHold(enabled: enabled, readerOpen: !readers.isEmpty, foreground: foreground)
        guard wanted != holding else { return }
        holding = wanted
        hold(wanted)
    }

    private static func shouldHold(enabled: Bool, readerOpen: Bool, foreground: Bool) -> Bool {
        struct Decision: Decodable { let hold: Bool }
        let request: [String: Bool] = ["enabled": enabled, "readerOpen": readerOpen, "foreground": foreground]
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              let result = try? ConverterFFIAdapter.shared.keepScreenOnJSON(request: data),
              let decision = try? JSONDecoder().decode(Decision.self, from: result) else { return false }
        return decision.hold
    }
}

/// The platform edge: the iOS idle timer, or a macOS display sleep assertion.
@MainActor
enum ScreenWakeLock {
#if os(iOS)
    static func set(_ hold: Bool) { UIApplication.shared.isIdleTimerDisabled = hold }
#else
    private static var assertion: IOPMAssertionID?

    static func set(_ hold: Bool) {
        if let assertion {
            IOPMAssertionRelease(assertion)
            self.assertion = nil
        }
        guard hold else { return }
        var created: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "EpubToMp3 reader keeps the screen on" as CFString, &created)
        if result == kIOReturnSuccess { assertion = created }
    }
#endif
}
