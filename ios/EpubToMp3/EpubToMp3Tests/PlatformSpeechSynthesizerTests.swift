import AVFoundation
import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

final class PlatformSpeechSynthesizerTests: XCTestCase {
    func testActualVoiceReceiptIsPerInvocationAndClearsProviderOnRecovery() throws {
        let first = PlatformSpeechVoiceReceipt()
        let unrelated = PlatformSpeechVoiceReceipt()
        let system = Data(#"{"chapterIndex":0,"engine":"system","modelId":null,"voice":null}"#.utf8)
        func fields(_ data: Data) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        _ = first.progress(system)
        // Selection alone is not recorded: the provider records only after WAV write succeeds.
        XCTAssertNil(try fields(first.chapter(Data(#"{"chapterIndex":0}"#.utf8)))["voice"] as? String)
        first.record(.init(identifier: "installed.luciana", name: "Luciana", language: "pt-BR", isCompact: false))
        _ = first.progress(Data(#"{"chapterIndex":1,"engine":"piper","modelId":"pt_BR-faber-medium"}"#.utf8))
        let chapter = try fields(first.chapter(Data(#"{"chapterIndex":0}"#.utf8)))
        XCTAssertEqual(chapter["engine"] as? String, "system")
        XCTAssertEqual(chapter["voice"] as? String, "Luciana (installed.luciana)")
        XCTAssertNil(try fields(unrelated.progress(system))["voice"] as? String,
                     "Another conversion must not inherit this invocation's system voice")
        _ = first.progress(Data(#"{"chapterIndex":0,"engine":"piper","modelId":"pt_BR-faber-medium","voice":null}"#.utf8))
        let recovered = try fields(first.chapter(Data(#"{"chapterIndex":0}"#.utf8)))
        XCTAssertEqual(recovered["engine"] as? String, "piper")
        XCTAssertEqual(recovered["modelId"] as? String, "pt_BR-faber-medium")
        XCTAssertNil(recovered["voice"] as? String)
    }

    func testVoiceReceiptEnrichesOnlySuccessfulSystemSelectionsInResult() throws {
        let receipt = PlatformSpeechVoiceReceipt()
        let manifest = Data(#"{"manifest":{"usedSelections":[{"engine":"piper","model_id":"pt_BR-faber-medium"},{"engine":"system","voice":null}]}}"#.utf8)
        XCTAssertEqual(receipt.manifest(manifest), manifest)
        receipt.record(.init(identifier: "installed.luciana", name: "Luciana", language: "pt-BR", isCompact: false))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: receipt.manifest(manifest)) as? [String: Any])
        let inner = try XCTUnwrap(object["manifest"] as? [String: Any])
        let selections = try XCTUnwrap(inner["usedSelections"] as? [[String: Any]])
        XCTAssertEqual(selections[0]["model_id"] as? String, "pt_BR-faber-medium")
        XCTAssertEqual(selections[1]["voice"] as? String, "Luciana (installed.luciana)")
        XCTAssertEqual(receipt.progress(Data("invalid".utf8)), Data("invalid".utf8))
    }

    func testSystemVoiceIsNeverEloquenceOrNoveltyAndIsRankedByQuality() {
        func voice(_ identifier: String, _ name: String, _ language: String = "en-US",
                   compact: Bool = true) -> InstalledSpeechVoicePolicy.Voice {
            .init(identifier: identifier, name: name, language: language, isCompact: compact)
        }
        let eddy = voice("com.apple.eloquence.en-US.Eddy", "Eddy")
        let novelty = voice("com.apple.speech.synthesis.voice.Albert", "Albert")
        let samantha = voice("com.apple.voice.compact.en-US.Samantha", "Samantha")
        let enhanced = voice("com.apple.voice.enhanced.en-US.Tom", "Tom", compact: false)
        let premium = voice("com.apple.voice.premium.en-US.Zoe", "Zoe", compact: false)
        func pick(_ voices: [InstalledSpeechVoicePolicy.Voice], _ language: String = "en-US") -> String? {
            InstalledSpeechVoicePolicy.select(language: language, voices: voices)
        }
        XCTAssertEqual(pick([eddy, novelty, samantha]), samantha.identifier)
        XCTAssertEqual(pick([samantha, enhanced, eddy]), enhanced.identifier)
        XCTAssertEqual(pick([enhanced, premium, samantha]), premium.identifier)
        XCTAssertNil(pick([eddy, novelty]), "A robotic voice is never a fallback")
        // Quality also beats the preferred region of a language with no region.
        let daniel = voice("com.apple.voice.premium.en-GB.Daniel", "Daniel", "en-GB", compact: false)
        XCTAssertEqual(pick([samantha, daniel], "en"), daniel.identifier)
        // pt-BR keeps Luciana, in her best installed quality.
        let luciana = voice("com.apple.voice.compact.pt-BR.Luciana", "Luciana", "pt-BR")
        let betterLuciana = voice("com.apple.voice.enhanced.pt-BR.Luciana", "Luciana", "pt-BR", compact: false)
        let eddyPortuguese = voice("com.apple.eloquence.pt-BR.Eddy", "Eddy", "pt-BR")
        XCTAssertEqual(pick([eddyPortuguese, luciana, betterLuciana], "pt-BR"), betterLuciana.identifier)
        XCTAssertNil(pick([eddyPortuguese], "pt-BR"))
    }

    func testCancelledSynthesisNeverRecordsAnInstalledVoice() async throws {
        let receipt = PlatformSpeechVoiceReceipt()
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: output) }
        let failed = await Task.detached {
            let provider = PlatformSpeechSynthesizer(onVoiceUsed: { receipt.record($0) })
            do {
                try provider.synthesizeWAV(text: "Cancelled", language: "pt-BR", output: output, cancelled: { true })
                return false
            } catch { return true }
        }.value
        XCTAssertTrue(failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let original = Data(#"{"manifest":{"usedSelections":[{"engine":"system","voice":null}]}}"#.utf8)
        XCTAssertEqual(receipt.manifest(original), original)
    }

    func testFallbackNoticeOccursOncePerJobAndNeverForEdge() {
        let edge = Data("{\"engine\":\"edge\"}".utf8)
        let system = Data("{\"engine\":\"system\"}".utf8)
        let firstJob = PlatformFallbackNoticeTracker()
        XCTAssertFalse(firstJob.shouldNotify(progress: edge))
        XCTAssertFalse(firstJob.shouldNotify(progress: Data("invalid".utf8)))
        XCTAssertTrue(firstJob.shouldNotify(progress: system))
        XCTAssertFalse(firstJob.shouldNotify(progress: system))
        XCTAssertTrue(PlatformFallbackNoticeTracker().shouldNotify(progress: system))
    }

    func testExplicitSystemPrimaryDoesNotConsumeTheFallbackNotice() {
        let tracker = PlatformFallbackNoticeTracker()
        let primary = Data(#"{"engine":"system","fallbackUsed":false}"#.utf8)
        let secondary = Data(#"{"engine":"system","fallbackUsed":true}"#.utf8)
        XCTAssertFalse(tracker.shouldNotify(progress: primary))
        XCTAssertTrue(tracker.shouldNotify(progress: secondary))
        XCTAssertFalse(tracker.shouldNotify(progress: secondary))
    }

    func testConfiguredSecondaryNoticeIsOncePerJob() {
        let tracker = PlatformFallbackNoticeTracker()
        let primary = Data(#"{"engine":"piper","fallbackUsed":false}"#.utf8)
        let secondary = Data(#"{"engine":"edge","fallbackUsed":true}"#.utf8)
        XCTAssertFalse(tracker.shouldNotify(progress: primary))
        XCTAssertTrue(tracker.shouldNotify(progress: secondary))
        XCTAssertFalse(tracker.shouldNotify(progress: secondary))
    }

    func testFaberIsAvailableAsAnExplicitOfflineProvider() {
        XCTAssertEqual(TtsSelection.selectableEngines, ["piper", "system", "edge"])
        XCTAssertEqual(ConversionOptions.selectedEngine(TtsSelection.piperEngine).engine, "piper")
        XCTAssertEqual(ConversionOptions.selectedEngine(TtsSelection.piperEngine).modelID, "pt_BR-faber-medium")
    }

    func testLucianaIsPreferredEvenWhenOnlyEnhancedVersionIsInstalled() {
        let voices: [InstalledSpeechVoicePolicy.Voice] = [
            .init(identifier: "compact.other", name: "Other", language: "pt-BR", isCompact: true),
            .init(identifier: "enhanced.luciana", name: "Luciana", language: "pt-BR", isCompact: false),
            .init(identifier: "portugal", name: "Luciana", language: "pt-PT", isCompact: true),
        ]
        XCTAssertEqual(InstalledSpeechVoicePolicy.select(language: "pt_BR", voices: voices), "enhanced.luciana")
        XCTAssertEqual(InstalledSpeechVoicePolicy.select(language: "pt", voices: voices), "enhanced.luciana")
        XCTAssertEqual(InstalledSpeechVoicePolicy.select(language: "pt-PT", voices: voices), "portugal")
        XCTAssertNil(InstalledSpeechVoicePolicy.select(language: "es-ES", voices: voices))
    }

    func testInstalledVoiceFallbackIsDeterministicAndNeverCrossesExplicitRegion() {
        let voices: [InstalledSpeechVoicePolicy.Voice] = [
            .init(identifier: "z.voice", name: "Other", language: "pt-BR", isCompact: true),
            .init(identifier: "a.voice", name: "Another", language: "pt-BR", isCompact: true),
            .init(identifier: "first", name: "Portugal", language: "pt-PT", isCompact: true),
        ]
        XCTAssertEqual(InstalledSpeechVoicePolicy.select(language: "pt", voices: voices), "a.voice")
        XCTAssertEqual(InstalledSpeechVoicePolicy.select(language: "PT-br", voices: Array(voices.reversed())), "a.voice")
        XCTAssertNil(InstalledSpeechVoicePolicy.select(language: "pt-BR", voices: [voices[2]]))
        XCTAssertNil(InstalledSpeechVoicePolicy.select(language: "pt-BR", voices: []))
    }

    func testLegacyPreferenceSnapshotRetainsAbsentPolicyAndExplicitNoFallback() throws {
        let data = Data(#"{"primary":{"engine":"piper","model_id":"pt_BR-faber-medium"},"secondary":null,"allow_online_fallback":false}"#.utf8)
        let preferences = try JSONDecoder().decode(TtsPreferences.self, from: data)
        XCTAssertNil(preferences.secondary)
        XCTAssertNil(preferences.policyVersion)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(preferences)) as? [String: Any])
        XCTAssertNil(object["policy_version"])
    }

    func testNativeFallbackPolicyRoundTripsWithoutChangingPrimaryIdentity() throws {
        let preferences = TtsPreferences(primary: .defaultPiper, secondary: .systemDefault,
                                         allowOnlineFallback: false, policyVersion: 2)
        let data = try JSONEncoder().encode(preferences)
        XCTAssertEqual(try JSONDecoder().decode(TtsPreferences.self, from: data), preferences)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["policy_version"] as? Int, 2)
        XCTAssertEqual(ConversionOptions.selectedEngine(TtsSelection.systemEngine).engine, "system")
        XCTAssertNil(ConversionOptions.selectedEngine(TtsSelection.systemEngine).modelID)
        XCTAssertEqual(preferences.primary.modelID, "pt_BR-faber-medium")
        XCTAssertFalse(preferences.allowOnlineFallback)
    }

    @MainActor
    func testSystemSpeechRejectsMainThreadBeforeBlocking() {
        XCTAssertThrowsError(try PlatformSpeechSynthesizer().synthesizeWAV(
            text: "Hello", language: "en-US", output: URL(fileURLWithPath: "/unused.wav"), cancelled: { false }
        ))
    }

    func testPreCancelledRequestCreatesNoArtifact() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let failed = await Task.detached {
            do {
                try PlatformSpeechSynthesizer().synthesizeWAV(text: "Hello", language: "en-US",
                                                            output: url, cancelled: { true })
                return false
            } catch { return ((error as? PlatformSpeechSynthesizer.Failure)?.message ?? error.localizedDescription).contains("cancelled") }
        }.value
        XCTAssertTrue(failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testUnavailableLocaleDoesNotUseAnUnrelatedVoice() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let failed = await Task.detached {
            do {
                try PlatformSpeechSynthesizer().synthesizeWAV(text: "Hello", language: "zz-ZZ",
                                                            output: url, cancelled: { false }, timeout: 5)
                return false
            } catch { return ((error as? PlatformSpeechSynthesizer.Failure)?.message ?? error.localizedDescription).contains("No installed system voice") }
        }.value
        XCTAssertTrue(failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testQueuedRequestCanCancelBeforeActiveRequestReleasesProvider() async throws {
        let activeRequest = HeldSpeechRequest()
        defer { activeRequest.release() }
        let provider = PlatformSpeechSynthesizer(requestLock: activeRequest.lock)
        let queued = expectation(description: "The request observes cancellation while another request owns speech")
        let cancellation = SpeechCancellationProbe()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let task = Task.detached {
            do {
                try provider.synthesizeWAV(text: "Hello", language: "en-US", output: url,
                                           cancelled: { cancellation.check { queued.fulfill() } }, timeout: 2)
                return false
            } catch { return ((error as? PlatformSpeechSynthesizer.Failure)?.message ?? error.localizedDescription).contains("cancelled while queued") }
        }
        await fulfillment(of: [queued], timeout: 2)
        cancellation.cancel()
        let cancelled = await task.value
        XCTAssertTrue(cancelled, "Cancellation must finish while the active request still owns the speech lock.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testTimeoutProducesNoArtifactAndNextRequestCanStart() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let result = await Task.detached {
            let provider = PlatformSpeechSynthesizer()
            do {
                try provider.synthesizeWAV(text: "Hello", language: "en-US", output: url,
                                           cancelled: { false }, timeout: -1)
                return false
            } catch {
                guard ((error as? PlatformSpeechSynthesizer.Failure)?.message ?? error.localizedDescription).contains("timed out") else { return false }
            }
            do {
                try provider.synthesizeWAV(text: "Hello", language: "zz-ZZ", output: url,
                                           cancelled: { false }, timeout: 5)
                return false
            } catch { return ((error as? PlatformSpeechSynthesizer.Failure)?.message ?? error.localizedDescription).contains("No installed system voice") }
        }.value
        XCTAssertTrue(result)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

}

final class PlatformSpeechSynthesizerOptInTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["EPUB2MP3_NATIVE_TTS_TEST"] == "1",
            "Enable EPUB2MP3_NATIVE_TTS_TEST=1 for actual installed Apple speech synthesis."
        )
    }

    func testCancellationDuringSystemSpeechCreatesNoArtifact() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let result = await Task.detached {
            let deadline = Date().addingTimeInterval(0.2)
            do {
                try PlatformSpeechSynthesizer().synthesizeWAV(
                    text: String(repeating: "Olá, este texto continua por bastante tempo. ", count: 500),
                    language: "pt-BR", output: url, cancelled: { Date() >= deadline }
                )
                return false
            } catch { return ((error as? PlatformSpeechSynthesizer.Failure)?.message ?? error.localizedDescription).contains("cancelled") }
        }.value
        XCTAssertTrue(result)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testRealSystemSpeechProducesMonoPCM16WAV() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try await Task.detached {
            try PlatformSpeechSynthesizer().synthesizeWAV(
                text: "Olá. Esta é uma voz local gratuita.", language: "pt-BR", output: url, cancelled: { false }
            )
        }.value
        let file = try AVAudioFile(forReading: url)
        XCTAssertGreaterThan(file.length, 0)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        let data = try Data(contentsOf: url)
        XCTAssertEqual(String(data: data.prefix(4), encoding: .utf8), "RIFF")
        XCTAssertEqual(data[34], 16)
        XCTAssertEqual(data[35], 0)
    }

    func testRealEnglishSpeechRetainsWordMarkersIncludingRepeatedWords() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try await Task.detached {
            try PlatformSpeechSynthesizer().synthesizeWAV(
                text: "The traveller said hello, hello again.", language: "en-US", output: url, cancelled: { false }
            )
        }.value
        let data = try Data(contentsOf: url)
        let marker = try XCTUnwrap(data.range(of: Data("spch".utf8)), "Generated audio must retain real word timing")
        let lengthStart = marker.upperBound
        let length = data[lengthStart..<(lengthStart + 4)].enumerated().reduce(0) { $0 + (Int($1.element) << ($1.offset * 8)) }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data[(lengthStart + 4)..<(lengthStart + 4 + length)]) as? [String: Any])
        let words = try XCTUnwrap(object["words"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(words.count, 6)
        let text = "The traveller said hello, hello again." as NSString
        let spoken = try words.map { word in
            text.substring(with: NSRange(location: try XCTUnwrap(word["location"] as? Int),
                                         length: try XCTUnwrap(word["length"] as? Int)))
        }
        XCTAssertEqual(spoken.filter { $0.trimmingCharacters(in: .punctuationCharacters).lowercased() == "hello" }.count, 2)
        let starts = try words.map { try XCTUnwrap($0["start"] as? Double) }
        XCTAssertEqual(starts, starts.sorted())
        XCTAssertGreaterThan(try XCTUnwrap(starts.last), 0.5)
    }
}

private final class SpeechCancellationProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var checked = false

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
    }

    func check(firstCheck: () -> Void) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if !checked { checked = true; firstCheck() }
        return cancelled
    }
}

private final class HeldSpeechRequest {
    let lock = NSLock()
    init() { lock.lock() }
    func release() { lock.unlock() }
}
