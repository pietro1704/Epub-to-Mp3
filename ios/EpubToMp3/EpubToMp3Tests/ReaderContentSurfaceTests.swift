#if os(iOS)
import PDFKit
import UIKit
import XCTest

@testable import EpubToMp3

@MainActor
final class ReaderContentSurfaceTests: XCTestCase {
    private func makeSurface() -> (ReaderContentSurface, UIView, UITextView, UIImageView) {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let scrollView = UIScrollView(frame: container.bounds)
        let textView = UITextView()
        let comicView = UIImageView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        let surface = ReaderContentSurface(
            readerView: container,
            scrollView: scrollView,
            textView: textView,
            comicPageImageView: comicView
        )
        surface.install()
        return (surface, container, textView, comicView)
    }

    func testPDFSurfaceDeactivatesReaderContentAndRestoresTextWithoutCrash() throws {
        let (surface, container, textView, comicView) = makeSurface()

        surface.mount(.pdf(URL(fileURLWithPath: "/tmp/reader-surface-test.pdf")))

        XCTAssertEqual(surface.kind, .pdf)
        XCTAssertTrue(textView.isHidden)
        XCTAssertFalse(textView.isUserInteractionEnabled)
        XCTAssertTrue(comicView.isHidden)
        XCTAssertFalse(comicView.isUserInteractionEnabled)
        let pdfView = try XCTUnwrap(container.subviews.compactMap { $0 as? PDFView }.first)
        XCTAssertEqual(pdfView.displayMode, .singlePageContinuous)
        XCTAssertEqual(pdfView.displayDirection, .vertical)

        surface.mount(.text)

        XCTAssertEqual(surface.kind, .text)
        XCTAssertFalse(textView.isHidden)
        XCTAssertTrue(textView.isUserInteractionEnabled)
        XCTAssertTrue(container.subviews.compactMap { $0 as? PDFView }.isEmpty)
    }

    func testComicSurfaceMakesTextInactiveAndRestoresOneActiveSurface() {
        let (surface, container, textView, comicView) = makeSurface()

        surface.mount(.comic)

        XCTAssertEqual(surface.kind, .comic)
        XCTAssertTrue(textView.isHidden)
        XCTAssertFalse(textView.isUserInteractionEnabled)
        XCTAssertFalse(comicView.isHidden)
        XCTAssertTrue(comicView.isUserInteractionEnabled)
        XCTAssertTrue(container.subviews.compactMap { $0 as? PDFView }.isEmpty)

        surface.mount(.text)

        XCTAssertEqual(surface.kind, .text)
        XCTAssertFalse(textView.isHidden)
        XCTAssertTrue(textView.isUserInteractionEnabled)
        XCTAssertTrue(comicView.isHidden)
        XCTAssertFalse(comicView.isUserInteractionEnabled)
    }

    /// The pages must not wait for the narration map, which reads the text of every page.
    func testPDFIsShownBeforeItsNarrationMapIsReady() async throws {
        let source = try PdfFixture.createPlainText(pages: (1...80).map { "Readable passage number \($0)." })
        let suite = "reader-surface-pdf-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: source)
        }
        let (surface, container, _, _) = makeSurface()
        // PDFView only reports a current page once it is laid out in a window.
        let window = UIWindow(frame: container.bounds)
        let host = UIViewController()
        host.view = container
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        var played = 0
        surface.configurePDF(.init(bookID: suite, settings: AppSettings(defaults: defaults),
            player: AudioPlayer(), defaults: defaults, toggleChrome: {},
            playFrom: { _ in played += 1 }, followPauseChanged: {},
            positionChanged: { _, _, _ in }))

        surface.mount(.pdf(source))
        let pdfView = try XCTUnwrap(container.subviews.compactMap { $0 as? PDFView }.first)
        for _ in 0..<2_000 where pdfView.document == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        let presentation = try XCTUnwrap(surface.pdfPresentation)
        XCTAssertNotNil(pdfView.document)
        container.layoutIfNeeded()
        pdfView.layoutIfNeeded()
        XCTAssertNil(presentation.audioMap, "The pages must be shown before the narration map is built")

        presentation.playFromCurrentPosition()
        for _ in 0..<2_000 where presentation.audioMap == nil { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertNotNil(presentation.audioMap)
        XCTAssertEqual(played, 1, "Listen pressed while the map was pending must start when it arrives")
        surface.mount(.text)
    }

    func testReplacingPDFDoesNotAccumulateViews() {
        let (surface, container, _, _) = makeSurface()

        surface.mount(.pdf(URL(fileURLWithPath: "/tmp/reader-surface-first.pdf")))
        surface.mount(.pdf(URL(fileURLWithPath: "/tmp/reader-surface-second.pdf")))

        XCTAssertEqual(surface.kind, .pdf)
        XCTAssertEqual(container.subviews.compactMap { $0 as? PDFView }.count, 1)
    }
}
#endif
