import XCTest
#if APP_FOUNDATION_HOST_TESTS
@testable import AppFoundation
#else
@testable import EpubToMp3
#endif

/// HIGHLIGHT-ESTIMATE-ANCHORS: without measured words the highlight restarts at each streamed
/// chunk and advances at that chunk's own speed.
final class ChunkAnchorHighlightTests: XCTestCase {
    /// A chunk tag as converter-core writes it.
    private func tag(sourceOffset: Int, sourceLength: Int) -> Data {
        let payload = Data("epubtomp3.chunk-anchor\0".utf8)
            + Data(#"{"version":1,"sourceOffset":\#(sourceOffset),"sourceLength":\#(sourceLength)}"#.utf8)
        var frame = Data("PRIV".utf8) + Data([0, 0, 0, UInt8(payload.count), 0, 0])
        frame.append(payload)
        let n = frame.count
        return Data([73, 68, 51, 3, 0, 0, UInt8((n >> 21) & 127), UInt8((n >> 14) & 127),
                     UInt8((n >> 7) & 127), UInt8(n & 127)]) + frame
    }

    func testEstimateStaysWithin300MillisecondsToTheEndOfA100SecondPage() throws {
        #if APP_FOUNDATION_HOST_TESTS
        try XCTSkipIf(ProcessInfo.processInfo.environment["EPUB2MP3_CONVERTER_FFI_DYLIB"] == nil,
                      "Needs the Rust dylib")
        #endif
        // Three chunks of equal text, read at different speeds; 99.6 s like a real measured page.
        let durations = [36.0, 30.1, 33.5]
        let chunks = (0..<3).map { chunk in
            (0..<10).map { "Frase \($0) do trecho \(chunk) segue calma pelo vale verde." }.joined(separator: " ")
        }
        let text = chunks.joined(separator: " ")
        // The rendered page differs in whitespace from the source text.
        let rendered = "Título\n\n" + text.replacingOccurrences(of: ". ", with: ".\n")
        var worst = 0.0
        var offset = 0
        for (chunk, duration) in zip(chunks, durations) {
            let length = chunk.unicodeScalars.count
            let alignment = try XCTUnwrap(SpeechAudioAlignment(tag: tag(sourceOffset: offset, sourceLength: length)),
                                          "A tag with only an anchor must be read")
            let anchor = try XCTUnwrap(alignment.chunk)
            XCTAssertNil(alignment.spokenWord(at: 1), "An anchor never identifies a word")
            let range = try XCTUnwrap(ReaderSpokenTextResolver.chunkRange(anchor, chapterText: text,
                                                                          renderedText: rendered))
            var searched = 0
            while let match = chunk.range(of: "Frase", range: chunk.index(chunk.startIndex, offsetBy: searched)..<chunk.endIndex) {
                let start = chunk.distance(from: chunk.startIndex, to: match.lowerBound)
                searched = start + 1
                let spokenAt = duration * Double(start) / Double(length)
                let sentence = (rendered as NSString).range(of: String(chunk[match.lowerBound...].prefix { $0 != "." }))
                // The first 10 ms step at which the estimate has reached this sentence.
                let reached = try XCTUnwrap(stride(from: 0.0, through: duration, by: 0.01).first { seconds in
                    (ReaderSpokenTextResolver.location(in: range, itemSeconds: seconds, itemDuration: duration) ?? -1)
                        >= sentence.location
                })
                worst = max(worst, abs(reached - spokenAt))
            }
            offset += length + 1
        }
        XCTAssertLessThan(worst, 0.3, "worst sentence-start error: \(worst) s")
        XCTAssertNil(ReaderSpokenTextResolver.location(in: NSRange(location: 0, length: 10),
                                                       itemSeconds: 1, itemDuration: .nan))
    }
}
