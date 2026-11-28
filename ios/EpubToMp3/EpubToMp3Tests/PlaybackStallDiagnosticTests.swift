import XCTest
@testable import EpubToMp3

@MainActor
final class PlaybackStallDiagnosticTests: XCTestCase {
    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("playback-stall.log") }
    private var text: String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func reports() -> Int { text.components(separatedBy: "playback stalled").count - 1 }

    func testAStalledPositionIsReportedOnceWithItsFactsAndItsRecovery() {
        let diagnostic = PlaybackStallDiagnostic(fileURL: file, threshold: 15)
        let stuck = PlaybackStallDiagnostic.Progress(item: nil, position: 42)
        for now in stride(from: 100.0, through: 114, by: 2) {
            diagnostic.observe(wantsAudio: true, progress: stuck, now: now) { ["queue=3"] }
        }
        XCTAssertEqual(reports(), 0, "Nothing is reported before the threshold.")
        for now in stride(from: 116.0, through: 160, by: 2) {
            diagnostic.observe(wantsAudio: true, progress: stuck, now: now) { ["queue=3"] }
        }
        XCTAssertEqual(reports(), 1, text)
        XCTAssertTrue(text.contains("queue=3"), text)
        diagnostic.observe(wantsAudio: true, progress: .init(item: nil, position: 43), now: 162) { [] }
        XCTAssertTrue(text.contains("playback resumed after 62 s"), text)
    }

    func testAdvancingOrPausedPlaybackIsNeverReported() {
        let diagnostic = PlaybackStallDiagnostic(fileURL: file, threshold: 15)
        for step in 0..<40 {
            diagnostic.observe(wantsAudio: true, progress: .init(item: nil, position: Double(step)),
                               now: Double(step) * 10) { [] }
        }
        for step in 0..<40 {
            diagnostic.observe(wantsAudio: false, progress: .init(item: nil, position: 39),
                               now: 400 + Double(step) * 10) { [] }
        }
        diagnostic.observe(wantsAudio: true, progress: .init(item: nil, position: 39), now: 900) { [] }
        XCTAssertEqual(text, "")
    }

    func testTheFileStaysUnderItsSizeLimitAndKeepsTheNewestReport() {
        let diagnostic = PlaybackStallDiagnostic(fileURL: file, threshold: 1, maximumBytes: 2_048)
        for episode in 0..<60 {
            let progress = PlaybackStallDiagnostic.Progress(item: nil, position: Double(episode))
            diagnostic.observe(wantsAudio: true, progress: progress, now: Double(episode * 10)) { [] }
            diagnostic.observe(wantsAudio: true, progress: progress, now: Double(episode * 10 + 5)) {
                ["episode=\(episode)"]
            }
        }
        XCTAssertLessThanOrEqual(text.utf8.count, 2_048)
        XCTAssertTrue(text.contains("episode=59"), text)
        XCTAssertFalse(text.contains("episode=0\n"), text)
    }

    func testAPlayerThatSaysItIsPlayingWithoutAudioRecordsPlayerAndJobState() throws {
        let name = "PlaybackStall.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        player.stallDiagnostic = PlaybackStallDiagnostic(fileURL: file, threshold: 15)
        player.isConverting = true
        player.playbackPlayingChanged(true)
        player.checkPlaybackStall(now: 10)
        player.checkPlaybackStall(now: 40)
        for fact in ["playback stalled", "player=none", "item=none", "converting=true", "job=none"] {
            XCTAssertTrue(text.contains(fact), "\(fact) missing in: \(text)")
        }
    }
}
