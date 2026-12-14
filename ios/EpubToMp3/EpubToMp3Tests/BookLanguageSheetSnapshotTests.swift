#if os(macOS)
import AppKit
import XCTest
@testable import EpubToMp3

/// Renders the macOS book language sheet into PNGs for the PR's visual evidence.
/// It only writes files when EPUB2MP3_MODELS_SNAPSHOT_DIR (or its marker file) is set.
@MainActor
final class BookLanguageSheetSnapshotTests: XCTestCase {
    /// A book of digits only (declared pt-BR): the converter cannot determine its language and asks,
    /// with the declared one preselected.
    func testAnUndeterminableBookAsksWithTheDeclaredLanguagePreselected() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("digits-\(UUID().uuidString).epub")
        try XCTUnwrap(Data(base64Encoded: Self.digitsOnlyBook)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var failure: Error?
        do {
            _ = try await RustConversionCoordinator().convert(bookURL: url, chapterStart: 0, chapterEnd: 0)
        } catch { failure = error }

        let context = try XCTUnwrap(BookLanguageUncertain.decode(try XCTUnwrap(failure)), "\(String(describing: failure))")
        XCTAssertEqual(context.preselect, "pt-BR")
        let (alert, popup, choices) = BookLanguagePicker.makeMacAlert(
            allowsAutomatic: false, selectedLanguage: context.preselect,
            explanation: L10n.string("language.inconclusive"), tags: context.tags(BookLanguagePicker.tags))
        XCTAssertEqual(choices[popup.indexOfSelectedItem], "pt-BR")
        XCTAssertTrue(alert.buttons[0].isEnabled)

        guard let directory = (try? String(contentsOfFile: "/tmp/epub2mp3-models-snapshot-dir", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        alert.window.isReleasedWhenClosed = false
        alert.layout()
        alert.window.center()
        alert.window.orderFront(nil)
        defer { alert.window.close() }
        for _ in 0..<20 { try await Task.sleep(nanoseconds: 50_000_000) }
        let image = try XCTUnwrap(CGWindowListCreateImage(.null, .optionIncludingWindow,
            CGWindowID(alert.window.windowNumber), [.boundsIgnoreFraming, .bestResolution]))
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("book-language-question.png"))
    }

    func testRenderTheSheetWithDetectionAndConflict() async throws {
        guard let directory = ProcessInfo.processInfo.environment["EPUB2MP3_MODELS_SNAPSHOT_DIR"]
            ?? (try? String(contentsOfFile: "/tmp/epub2mp3-models-snapshot-dir", encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        else { throw XCTSkip("Set EPUB2MP3_MODELS_SNAPSHOT_DIR to render") }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let json = """
        {"declared":"en-US","confirmed":null,"languages":[],"samples_examined":1,"inconclusive_samples":0,\
        "profile":{"class":"monolingual","primary":"pt","incidental":["fr","la"],\
        "languages":[{"language":"pt","chars":980,"fraction":0.98,"longest_section_chars":980}]}}
        """
        let analysis = try JSONDecoder().decode(BookLanguageAnalysis.self, from: Data(json.utf8))
        let detected = try XCTUnwrap(BookLanguageSheetSummary(analysis: analysis)).text
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let (alert, _, _) = BookLanguagePicker.makeMacAlert(
                allowsAutomatic: true, selectedLanguage: nil,
                explanation: detected + "\n\n" + L10n.string("language.correctionHelp"),
                tags: ["pt", "pt-BR", "en", "es"])
            alert.window.appearance = NSAppearance(named: appearance)
            alert.window.isReleasedWhenClosed = false
            alert.layout()
            alert.window.center()
            alert.window.orderFront(nil)
            for _ in 0..<20 { try await Task.sleep(nanoseconds: 50_000_000) }
            let image = try XCTUnwrap(CGWindowListCreateImage(.null, .optionIncludingWindow,
                CGWindowID(alert.window.windowNumber), [.boundsIgnoreFraming, .bestResolution]))
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("book-language-sheet-\(name).png"))
            alert.window.close()
        }
    }

    private static let digitsOnlyBook = "UEsDBBQAAAAAAAAAIVxvYassFAAAABQAAAAIAAAAbWltZXR5cGVhcHBsaWNhdGlvbi9lcHViK3ppcFBLAwQUAAAACAAAACFcNchXmooAAADRAAAAFgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWxVjUEOwiAQRa9CZmtadEsAzzLSqRJhhgA1enuJi6q7n/yX9+z5mZN6UG1R2MFpPsLZ2yDcMTLV/0cNlpuDrbIRbLEZxkzN9GCkEC8StkzczQczuwS8rSJ9jYnad6p1S2kq2G8OwixlBZVpiTj1VyEHWEqKAfuIa6FLaQMNd7zSYdhBe6t/nHpv+TdQSwMEFAAAAAgAAAAhXH1OZFgNAQAAOAIAAAUAAABjLm9wZpWS0W6DMAxFfwXldQITNmkaAirtE/YHUWJaayGkwbTs75eGtrRv21vi63vsG6XZLYPNThgmGl0rZFGKXdd4pb/VHrOouakVB2ZfA5zP54KM74sx7KEqy3cYfS8282s0Z7Oj44w5GXRMPWFoBYmuGZCVUaxWZG30nernYBPRaECLQ/RNIAsJ0WV0vYEyMoklP+RbA09S6mRii5u6Xi+CVW4/xzid5/zzK4n3UgO3zeKOylGPE3cNMQ5pnBPZIWAfD8Vy4MGKbEBDKucfj61Q3lvSimN6SPLLcmnxYfQYmDA+nVMnAQ9ALW9ELf+OfCJUd0L1LwJs+SZPDldmJEXsdaPboMdilbxXB1x/RvcLUEsDBBQAAAAIAAAAIVyi71k8iwAAANMAAAAHAAAAbi54aHRtbFXNTQ6DIBQE4KsQDsBTu2ggz3eFbryAP1hMUIjSorcv1DSNm9nMlxk0YbZsn+2y1dyE4BVAjFHEm3DrE0opJezZ8BMp7V/dRU6DH7+2Koo7OL9xws4NB+HSvlnmKhxe1zy4PlXOEtqJsGVm1WPN+1Kc+/RYNEJLCLm+kOpHmuj+BPIUpJOU5yFkRR9QSwMEFAAAAAgAAAAhXAvYgIB7AAAAcwEAAAgAAABjMS54aHRtbOXQSw7CIBRG4a38YS6XC31Ic8vAJbgDjUkZ0JYoCXX3SlyGszP4RkdiWROONW2vWcVS8kRUa9XV6f25EHvv6WhGNTSl27bMKpfT5aqC3PfHO0jkwJ47sNA3JQe2cB36AeNZwxuwtwbW2EHDoccIZrDTQvlfNP1OURsZPlBLAwQUAAAACAAAACFcDK5AWnwAAABzAQAACAAAAGMyLnhodG1s5dBLDsIgFEbhrfxhLpcLfUhzy8AluAONSRnQligJdfdKXIazM/hGR2JZE441ba9ZxVLyRFRr1dXp/bkQe+/paEY1NKXbtswql9PlqoLc98c7SOTAnjtYoW9KDmzhOvQDxrOGN2BvDayxg4ZDjxHMYKeF8r9o+p2iNjJ8AFBLAQIUAxQAAAAAAAAAIVxvYassFAAAABQAAAAIAAAAAAAAAAAAAACAAQAAAABtaW1ldHlwZVBLAQIUAxQAAAAIAAAAIVw1yFeaigAAANEAAAAWAAAAAAAAAAAAAACAAToAAABNRVRBLUlORi9jb250YWluZXIueG1sUEsBAhQDFAAAAAgAAAAhXH1OZFgNAQAAOAIAAAUAAAAAAAAAAAAAAIAB+AAAAGMub3BmUEsBAhQDFAAAAAgAAAAhXKLvWTyLAAAA0wAAAAcAAAAAAAAAAAAAAIABKAIAAG4ueGh0bWxQSwECFAMUAAAACAAAACFcC9iAgHsAAABzAQAACAAAAAAAAAAAAAAAgAHYAgAAYzEueGh0bWxQSwECFAMUAAAACAAAACFcDK5AWnwAAABzAQAACAAAAAAAAAAAAAAAgAF5AwAAYzIueGh0bWxQSwUGAAAAAAYABgBOAQAAGwQAAAAA"
}
#endif
