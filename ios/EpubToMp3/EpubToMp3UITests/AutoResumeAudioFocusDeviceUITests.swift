#if DEBUG
import AVFoundation
import XCTest

@MainActor
final class AutoResumeAudioFocusDeviceUITests: XCTestCase {
    func testAutoResumeInterruptsTheRunnerAudioSession() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestIsolatedSettings", "-uiTestAutoResumeFixture",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback)
        try session.setActive(true)
        defer { try? session.setActive(false, options: .notifyOthersOnDeactivation) }

        let player = try AVAudioPlayer(data: Self.tone())
        player.numberOfLoops = -1
        defer { player.stop() }
        let interruption = expectation(forNotification: AVAudioSession.interruptionNotification, object: session) { note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            return type == AVAudioSession.InterruptionType.began.rawValue
        }
        XCTAssertTrue(player.play())
        XCTAssertTrue(player.isPlaying)

        app.launch()
        defer { app.terminate() }
        let transport = app.buttons["miniPlayer.playPause"].firstMatch
        XCTAssertTrue(transport.waitForExistence(timeout: 20))
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Pause"), object: transport)
        XCTAssertEqual(XCTWaiter.wait(for: [playing, interruption], timeout: 20), .completed,
                       "Automatic playback must start and interrupt the runner's live audio session.")
    }

    private static func tone() -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
        }
        let rate: UInt32 = 8_000
        data.append(contentsOf: "RIFF".utf8)
        append(36 + rate * 2)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(rate)
        append(rate * 2)
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(rate * 2)
        for sample in 0..<Int(rate) {
            append(Int16(sin(Double(sample) * 2 * .pi * 220 / Double(rate)) * 500))
        }
        return data
    }
}
#endif
