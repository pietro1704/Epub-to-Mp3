#if canImport(PDFKit)
import XCTest
@testable import EpubToMp3

final class PDFReadingAudioMapInputsTests: XCTestCase {
    /// Each read of a long PDF takes seconds and neither needs the other; Listen waits for both.
    func testNarrationTextAndPageTextsAreReadAtTheSameTime() {
        let pagesStarted = DispatchSemaphore(value: 0)
        var overlapped = false
        let inputs = PDFReadingAudioMap.readInputs(
            metadata: {
                overlapped = pagesStarted.wait(timeout: .now() + 5) == .success
                return Data("narration".utf8)
            },
            pageTexts: {
                pagesStarted.signal()
                return ["page"]
            })
        XCTAssertTrue(overlapped, "the page texts must be read while the narration text is being read")
        XCTAssertEqual(inputs.metadata, Data("narration".utf8))
        XCTAssertEqual(inputs.pageTexts, ["page"])
    }

    func testPagesAreReadAtTheSameTimeAndStayInOrder() {
        let anotherPageStarted = DispatchSemaphore(value: 0)
        let overlapped = DispatchSemaphore(value: 0)
        let texts = PDFReadingAudioMap.readPages(count: 40, workers: 2) {
            { page in
                if page == 1 { anotherPageStarted.signal() }
                if page == 0, anotherPageStarted.wait(timeout: .now() + 5) == .success { overlapped.signal() }
                return "page \(page)"
            }
        }
        XCTAssertEqual(texts, (0..<40).map { "page \($0)" })
        XCTAssertEqual(overlapped.wait(timeout: .now()), .success, "page 1 must be read while page 0 is being read")
    }
}

/// Runs every shared contract case of converter-core against what Apple binds over FFI
/// (`pdfReadingMap`, `chapterDownloads`, `conversionQueue`, `conversionChapterProgress`, `libraryRecentOrder`,
/// `playbackResumeRewind`, `chapterDurationEstimate`, `sentenceTiming`) and mirrors
/// (`playbackClock`, `followPairing`, `chapterWordCount`).
final class SharedContractsTests: XCTestCase {
    /// converter-core's fixture for a book's backup exclusion: the same steps through the Apple binding.
    func testAppleMatchesTheBackupExclusionFixture() throws {
        let root = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        #if os(iOS) && !targetEnvironment(simulator)
        throw XCTSkip("The contract files live in the source checkout")
        #endif
        let file = root.appendingPathComponent("crates/converter-core/tests/fixtures/library_book_backup_exclusion.json")
        let contract = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let input = try XCTUnwrap(contract["input"] as? [String: Any])
        let steps = try XCTUnwrap(input["steps"] as? [[String: Any]])
        var metadata = try XCTUnwrap(input["metadata"] as? [String: Any])
        var actual: [Any] = []
        for step in steps {
            var request: [String: Any] = ["metadata": metadata]
            if let flag = step["excludedFromBackup"] { request["excludedFromBackup"] = flag }
            let output = try ConverterFFIAdapter().libraryBookBackupExclusionJSON(
                request: JSONSerialization.data(withJSONObject: request))
            let answer = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
            metadata = try XCTUnwrap(answer["metadata"] as? [String: Any])
            actual.append(answer)
        }
        XCTAssertEqual(actual as NSArray, try XCTUnwrap(contract["expected"] as? NSArray))
    }

    func testAppleMatchesTheContractCasesItBindsOrMirrors() throws {
        let root = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let directory = root.appendingPathComponent("crates/converter-core/tests/contracts")
        #if os(iOS) && !targetEnvironment(simulator)
        throw XCTSkip("The contract files live in the source checkout")
        #endif
        let operations: [String: ([String: Any]) throws -> NSDictionary] = [
            "pdfReadingMap": { input in
                let output = try ConverterFFIAdapter().pdfReadingMapJSON(
                    request: JSONSerialization.data(withJSONObject: input))
                return try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? NSDictionary)
            },
            "chapterDownloads": { input in
                let output = try ConverterFFIAdapter().chapterDownloadsJSON(
                    request: JSONSerialization.data(withJSONObject: input))
                return try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? NSDictionary)
            },
            "conversionQueue": { input in
                let output = try ConverterFFIAdapter().conversionQueueJSON(
                    request: JSONSerialization.data(withJSONObject: input))
                return try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? NSDictionary)
            },
            "libraryRecentOrder": { input in
                let output = try ConverterFFIAdapter().libraryRecentOrderJSON(
                    request: JSONSerialization.data(withJSONObject: input))
                return try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? NSDictionary)
            },
            "conversionChapterProgress": { input in
                let output = try ConverterFFIAdapter().conversionChapterProgressJSON(
                    request: JSONSerialization.data(withJSONObject: input))
                return try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? NSDictionary)
            },
            "playbackResumeRewind": { input in
                let resumes = try XCTUnwrap(input["resumes"] as? [[String: Any]])
                return try ["rewinds": resumes.map { resume in
                    let output = try ConverterFFIAdapter().playbackResumeRewindJSON(
                        request: JSONSerialization.data(withJSONObject: resume))
                    return try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? NSDictionary)
                }]
            },
            "chapterDurationEstimate": { input in
                let output = try ConverterFFIAdapter().chapterDurationEstimatesJSON(
                    request: JSONSerialization.data(withJSONObject: input))
                return try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? NSDictionary)
            },
            "sentenceTiming": { input in
                let chapters = try XCTUnwrap(input["chapters"] as? [[String: Any]])
                return try ["results": chapters.map { chapter in
                    let output = try ConverterFFIAdapter().sentenceTimingJSON(
                        request: JSONSerialization.data(withJSONObject: chapter))
                    return try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? NSDictionary)
                }]
            },
            "chapterWordCount": { input in
                let texts = try XCTUnwrap(input["texts"] as? [[String: Any]])
                return try ["words": texts.map { entry -> Int in
                    let text = try XCTUnwrap(entry["text"] as? String)
                    return ChapterPlaybackTimeline.wordCount(text, fromScalarOffset: entry["textOffset"] as? Int ?? 0)
                }]
            },
            "playbackClock": { input in
                let times = try XCTUnwrap(input["times"] as? [[String: Double]])
                return try ["seconds": times.map { time in
                    try PlaybackChapterQueue.clockSeconds(audioSeconds: XCTUnwrap(time["audioSeconds"]),
                                                          speed: XCTUnwrap(time["speed"]))
                }]
            },
            "followPairing": { input in
                let steps = try XCTUnwrap(input["steps"] as? [[String: Any]])
                var pairing = ReaderFollowNarration()
                var turns: [Any] = []
                for step in steps {
                    switch try XCTUnwrap(step["type"] as? String) {
                    case "manualTurn":
                        pairing.apply(.manualPageTurn)
                    case "resume":
                        pairing.apply(.goToReading)
                    case "narrated":
                        let shown = try XCTUnwrap(step["shown"] as? Int)
                        let follow = try XCTUnwrap(step["follow"] as? Bool)
                        if let narrated = step["narrated"] as? Int {
                            let should = pairing.shouldFollow(
                                paired: narrated == shown,
                                isNarrating: follow,
                                spokenPage: narrated)
                            turns.append(should ? narrated : NSNull())
                        } else {
                            turns.append(NSNull())
                        }
                    case let other:
                        XCTFail("unknown follow step \(other)")
                    }
                }
                return ["turns": turns]
            },
        ]
        // Contracts Apple does not bind yet: Rust and the browser run them; the Apple client gets
        // the narrated words through the FFI in its own change (NARRATE-QUOTES, owner apple).
        let rustAndWebOnly: Set<String> = ["narratedQuotationMarks"]
        var covered: Set<String> = []
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where file.pathExtension == "json" {
            let contract = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            let operation = try XCTUnwrap(contract["operation"] as? String)
            if rustAndWebOnly.contains(operation) { continue }
            let run = try XCTUnwrap(operations[operation], "\(file.lastPathComponent): unbound operation \(operation)")
            let actual = try run(XCTUnwrap(contract["input"] as? [String: Any]))
            XCTAssertEqual(actual, try XCTUnwrap(contract["expected"] as? NSDictionary), file.lastPathComponent)
            covered.insert(operation)
        }
        XCTAssertEqual(covered, Set(operations.keys))
    }
}
#endif
