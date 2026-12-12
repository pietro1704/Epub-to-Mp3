#if DEBUG
import XCTest

/// Proof of the launch screen on a real iPhone, in light and dark appearance. The app is terminated,
/// a background queue starts grabbing screenshots back to back, and only then the icon is tapped, so
/// the frames cover the launch before the main-thread tap returns. Frames are attached with
/// `.keepAlways`; the device appearance is restored afterwards.
final class LaunchScreenDeviceUITests: XCTestCase {
    func testLaunchScreenLight() { captureLaunch(in: .light, name: "light") }
    func testLaunchScreenDark() { captureLaunch(in: .dark, name: "dark") }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        private(set) var shots: [(Date, XCUIScreenshot)] = []
        func run() {
            while true {
                lock.lock(); let done = stopped; lock.unlock()
                if done { return }
                let shot = XCUIScreen.main.screenshot()
                lock.lock(); shots.append((Date(), shot)); lock.unlock()
            }
        }
        func stop() { lock.lock(); stopped = true; lock.unlock() }
    }

    private func captureLaunch(in appearance: XCUIDevice.Appearance, name: String) {
        continueAfterFailure = false
        let original = XCUIDevice.shared.appearance
        XCUIDevice.shared.appearance = appearance
        defer { XCUIDevice.shared.appearance = original }

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.press(.home)
        let icon = springboard.icons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Epub")).firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 10), "The app icon must be on the Home Screen.")
        for toEarlierPages in [true, false] {
            var pages = 0
            while !icon.isHittable && pages < 8 {
                if toEarlierPages { springboard.swipeRight() } else { springboard.swipeLeft() }
                pages += 1
            }
            if icon.isHittable { break }
            XCUIDevice.shared.press(.home)
        }
        XCTAssertTrue(icon.isHittable, "The app icon must be reachable on some Home Screen page.")

        let recorder = Recorder()
        let finished = expectation(description: "recorder finished")
        DispatchQueue.global(qos: .userInteractive).async {
            recorder.run()
            finished.fulfill()
        }
        let start = Date()
        icon.tap()
        Thread.sleep(forTimeInterval: 2.0)
        recorder.stop()
        wait(for: [finished], timeout: 30)

        for (index, entry) in recorder.shots.enumerated() {
            let attachment = XCTAttachment(screenshot: entry.1)
            attachment.name = String(format: "launch-\(name)-%02d-t%04dms", index, Int(entry.0.timeIntervalSince(start) * 1000))
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertGreaterThan(recorder.shots.count, 1)
        app.terminate()
    }
}
#endif
