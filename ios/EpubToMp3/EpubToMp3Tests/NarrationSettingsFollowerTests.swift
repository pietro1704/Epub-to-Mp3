import XCTest
@testable import EpubToMp3

/// Pietro 12/13: a setting changed while audio played kept the old setting for the audio still to come.
@MainActor
final class NarrationSettingsFollowerTests: XCTestCase {
    func testSettingChangedWhileListeningRestartsTheUpcomingAudioWithIt() async throws {
        let suite = "narration-follower-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let settings = AppSettings(defaults: defaults)
        let library = LibraryStore(defaults: defaults, defaultsKey: "library", importDirectory: directory)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let book = BookEntity(id: "book", title: "book", bookmark: Data([1]),
                              displayFilename: "book.epub", addedAt: Date())
        let session = ReaderListeningSession(
            player: player, playerPresentation: PlayerPresentation(defaults: defaults),
            conversionExecutor: { _, _, _, _, _, _, _, _, _ in throw CancellationError() },
            currentBookID: { "book" },
            openBook: { _ in
                try await Task.sleep(nanoseconds: 60_000_000_000)
                throw CancellationError()
            }, recordConversion: { _, _ in }, reportFailure: { _ in })
        defer { session.cancel() }
        session.start(book: book, priority: 2, pageRatio: 0.5, catalog: [],
                      conversionOptions: NarrationConversionOptions.current(for: settings.ttsPreferences),
                      presentsFullPlayer: false)
        var restarts: [(change: ReaderVoiceChange, options: ConversionOptions)] = []
        let restarted = expectation(description: "The upcoming audio is synthesized with the new setting")
        let request = ReaderVoicePickerRequest(settings: settings, library: library, player: player,
            currentContext: { session.voicePickerContext(for: book) },
            restart: { change, options in
                restarts.append((change, options))
                restarted.fulfill()
            })
        let follower = NarrationSettingsFollower(settings: settings) { await request.applyChangedSettings() }

        settings.silenceTrim = .strong
        await fulfillment(of: [restarted], timeout: 10)

        XCTAssertEqual(restarts.first?.options.ttsPreferences?.silenceTrim, .strong)
        XCTAssertEqual(restarts.first?.change.chapter, 2)
        XCTAssertEqual(restarts.first?.change.pageRatio, 0.5)
        withExtendedLifetime(follower) {}
    }
}
