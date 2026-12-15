import XCTest
@testable import EpubToMp3

final class ActiveVoiceLogTests: XCTestCase {
    func testLineNamesEngineVoiceLanguageAndFallback() throws {
        let line = try XCTUnwrap(ActiveVoiceLog.line(jobId: "j1", engine: "piper", voice: "pt_BR-faber-medium",
                                                     language: "pt", speechFallback: false))
        XCTAssertEqual(line, "[voice] job=j1 engine=piper voice=pt_BR-faber-medium language=pt systemFallback=false")
    }

    func testNothingIsLoggedBeforeTheVoiceIsKnown() {
        XCTAssertNil(ActiveVoiceLog.line(jobId: "j1", engine: nil, voice: nil, language: "pt", speechFallback: false))
    }

    func testAFallbackChangesTheLine() {
        let primary = ActiveVoiceLog.line(jobId: "j", engine: "piper", voice: "v", language: "pt", speechFallback: false)
        let fallback = ActiveVoiceLog.line(jobId: "j", engine: "piper", voice: "v", language: "pt", speechFallback: true)
        XCTAssertNotEqual(primary, fallback)
    }
}
