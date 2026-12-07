#if os(iOS)
import AVFoundation
import XCTest
@testable import EpubToMp3

/// Opt-in on-device timing: one chapter-sized passage (original text) rendered with the installed Faber model.
@MainActor
final class PiperChapterTimingTests: XCTestCase {
    func testFaberRendersAChapterSizedPassageAndReportsRealTimeFactor() async throws {
        let root = try XCTUnwrap(LocalSpeechModelReadiness.ttsModelsRoot())
        let sentences = [
            "A manhã começou fria, e o vento trazia o cheiro da chuva que havia caído durante a noite.",
            "Na praça, os vendedores armavam as barracas devagar, conversando sobre o preço do pão e do café.",
            "Maria atravessou a rua com o guarda-chuva fechado, olhando para as janelas do sobrado onde morava a avó.",
            "Ela bateu duas vezes, esperou um instante e ouviu os passos lentos que se aproximavam pelo corredor.",
            "— Entre, minha filha — disse a velha. — Estava pensando em você; o chá ainda está quente.",
            "Sentaram-se à mesa, e por muito tempo falaram das cartas antigas, dos parentes distantes e das viagens que nunca fizeram."
        ]
        var text = ""
        var i = 0
        while text.count < 6500 { text += sentences[i % sentences.count] + " "; i += 1 }
        let current = SpeechModelLibraryTarget.current()
        let target = SpeechModelLibraryTarget(language: "pt-BR", platform: current.platform,
            androidAPI: current.androidAPI, architecture: current.architecture,
            osVersion: current.osVersion, modelsRoot: root)
        let snapshot = try ConverterFFIAdapter().speechModelSnapshot(target: target, probeRuntime: true)
        let state = SpeechModelLibraryViewState(snapshot: snapshot)
        let entry = try XCTUnwrap(state.entries.first { $0.identity.modelID == "pt_BR-faber-medium" })
        XCTAssertEqual(entry.installation.state, .installed)
        let selection = try XCTUnwrap(state.selection(for: entry))
        let adapter = ConverterFFIAdapter()
        var options = ConversionOptions(engine: "piper", language: "pt-BR", modelsRoot: root.path,
            modelID: "pt_BR-faber-medium", espeakDataDirectory: Bundle.main.resourceURL?.path)
        options.ttsPreferences = TtsPreferences(primary: selection, secondary: nil, allowOnlineFallback: false)
        // The audition entry point renders short passages: render the chapter text in paragraph-sized pieces.
        var pieces: [String] = []
        var buffer = ""
        for s in text.components(separatedBy: ". ") where !s.isEmpty {
            buffer += s + ". "
            if buffer.count > 150 { pieces.append(buffer); buffer = "" }
        }
        if !buffer.isEmpty { pieces.append(buffer) }
        var wall = 0.0, duration = 0.0, chars = 0
        for (index, piece) in pieces.enumerated() {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("faber-timing-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let output = directory.appendingPathComponent("preview.mp3")
            let control = try adapter.makePlaybackControl()
            let started = Date()
            do {
                try await Task.detached(priority: .userInitiated) {
                    try adapter.audition(text: piece, options: options, output: output, control: control)
                }.value
            } catch {
                NSLog("[Timing] audition failed: %@ root=%@ models=%@", String(describing: error), root.path,
                      String(describing: try? FileManager.default.contentsOfDirectory(atPath: root.path)))
                throw error
            }
            let elapsed = Date().timeIntervalSince(started)
            let seconds = try AVAudioPlayer(contentsOf: output).duration
            if index < 2 { NSLog("[Timing] piece %d chars=%d wall=%.2fs audio=%.2fs", index, piece.count, elapsed, seconds) }
            wall += elapsed; duration += seconds; chars += piece.count
        }
        NSLog("[Timing] faber pieces=%d chars=%d wall=%.2fs audio=%.2fs rtf=%.2fx chars_per_s=%.1f",
              pieces.count, chars, wall, duration, duration / wall, Double(chars) / wall)
        XCTAssertGreaterThan(duration, 0)
    }
}
#endif
