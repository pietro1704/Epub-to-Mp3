#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

/// Opens the real reader on a synthetic dialogue chapter and checks what each page actually shows.
@MainActor
final class ReaderPageBottomLineTests: XCTestCase {
    func testDialoguePagesNeverShowACutLineWithSmallTextOverrides() async throws {
        try await assertNoCutLines { settings in
            settings.readerFontSize = 0
            settings.readerOverrideFontSize = true
            settings.readerLineSpacing = 0
            settings.readerOverrideLineSpacing = true
            settings.readerTextAlignment = .left
            settings.readerOverrideTextAlignment = true
            settings.readerMargin = 16
        }
    }

    func testDialoguePagesNeverShowACutLineWithDefaultText() async throws {
        try await assertNoCutLines { _ in }
    }

    private func assertNoCutLines(configure: (AppSettings) -> Void) async throws {
        let id = "BottomLine-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let keys = ["readerWarmBookIDs.v1", ReaderSessionState.currentlyReadingBookIDKey,
                    AudioPlayer.readerCurrentChapterIndexDefaultsKey, AudioPlayer.readerCurrentPageRatioDefaultsKey,
                    AudioPlayer.readerCurrentSentenceIdDefaultsKey]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            LocalFulltextCache.evict(bookId: id); ReaderProgressStore.evict(bookId: id)
            defaults.removePersistentDomain(forName: id)
            for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) }
        }
        let settings = AppSettings(defaults: defaults)
        settings.readerTheme = .light
        settings.readerLayout = .paginated
        settings.pageTurnStyle = .none
        configure(settings)

        var body = "<h1>Synthetic chapter</h1>"
        let replies = ["— Not yet.", "— Poor Ulot.", "— The caravan left before the sun rose over the eastern ridge, and nobody saw it go.",
                       "— Why?", "He waited for a long moment, weighing the words that the old guide had spoken about the road.",
                       "— Then we walk, said the younger one, and we do not stop until the water tower is behind us."]
        for index in 0..<90 {
            body += "<p>\(replies[(index * 5 + index / 7) % replies.count])</p>"
            if index % 11 == 10 { body += "<p>&#160;</p>" }
        }
        let text = EpubHtmlRenderer.plainText(from: body)
        let chapter = EbookFulltext.Chapter(index: 1, name: "Synthetic chapter", text: text, html: body,
            css: nil, charCount: text.count, segments: nil)
        let payload = EbookFulltext(jobId: id, bookTitle: "Synthetic dialogue", bookAuthor: nil, chapters: [chapter])
        try JSONEncoder().encode(payload).write(to: try XCTUnwrap(LocalFulltextCache.storageURL(bookId: id)), options: .atomic)
        let book = BookEntity(id: id, title: "Synthetic dialogue", bookmark: Data([1]), displayFilename: "fixture.epub", addedAt: Date())
        defaults.set(try JSONEncoder().encode([book]), forKey: "library.\(id)")
        ReaderProgressStore.save(bookId: id, chapterIndex: 0, offsetFraction: 0)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        let controller = BookOpenScreenController(book: book, library: LibraryStore(defaults: defaults, defaultsKey: "library.\(id)"),
            settings: settings, bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "fixture"), player: player)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        defer { window.isHidden = true; window.rootViewController = nil; player.stop() }
        window.rootViewController = controller
        window.makeKeyAndVisible()

        let textView = try XCTUnwrap(find(controller.view, "reader.content") as? UITextView)
        let scrollView = try XCTUnwrap(find(controller.view, "reader.viewport") as? UIScrollView)
        try await settle(window)
        for _ in 0..<300 where controller.isLoadingBookContent || textView.attributedText.length < 500 {
            try await settle(window)
        }
        XCTAssertGreaterThan(textView.attributedText.length, 500)

        for chromeHidden in [false, true, false] {
            _ = controller.applyChromeVisibility(chromeHidden)
            try await settle(window)
            scrollView.setContentOffset(.zero, animated: false)
            try await settle(window)
            var violations: [String] = []
            var pages = 0
            var previous: CGFloat = -1
            while scrollView.contentOffset.y > previous + 0.5, pages < 60 {
                previous = scrollView.contentOffset.y
                pages += 1
                violations += cutLines(page: pages, textView: textView, scrollView: scrollView, host: controller.view)
                if scrollView.contentOffset.y + scrollView.bounds.height >= textView.bounds.height - 1 { break }
                controller.perform(NSSelectorFromString("turnPageRight"))
                try await settle(window)
            }
            XCTAssertGreaterThan(pages, 2, "chromeHidden=\(chromeHidden)")
            XCTAssertTrue(violations.isEmpty,
                "chromeHidden=\(chromeHidden) pages=\(pages) viewport=\(scrollView.frame)\n" + violations.prefix(8).joined(separator: "\n"))
        }
    }

    /// Lines that are drawn only in part: neither fully on screen nor fully hidden.
    private func cutLines(page: Int, textView: UITextView, scrollView: UIScrollView, host: UIView) -> [String] {
        let viewport = scrollView.convert(scrollView.bounds, to: host)
        let drawable = viewport.intersection(textView.convert(textView.bounds, to: host))
        let masks = host.subviews.filter {
            type(of: $0) == UIView.self && $0.accessibilityElementsHidden && !$0.isHidden
        }.map(\.frame)
        let manager = textView.layoutManager
        manager.ensureLayout(for: textView.textContainer)
        let inset = textView.textContainerInset
        var result: [String] = []
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: textView.textContainer)) { _, used, _, glyphs, _ in
            let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let line = (textView.attributedText.string as NSString).substring(with: characters)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return }
            let frame = textView.convert(used.offsetBy(dx: inset.left, dy: inset.top), to: host)
            guard frame.maxY > viewport.minY + 1.5, frame.minY < viewport.maxY - 1.5 else { return }
            var top = max(frame.minY, drawable.minY)
            var bottom = min(frame.maxY, drawable.maxY)
            for mask in masks where mask.minY < bottom && mask.maxY > top {
                if mask.minY <= top { top = min(bottom, mask.maxY) } else { bottom = max(top, mask.minY) }
            }
            let shown = max(0, bottom - top)
            if shown > 1.5, shown < frame.height - 1.5 {
                result.append("page \(page) offset \(scrollView.contentOffset.y): shows \(shown) of \(frame.height)pt, y \(frame.minY)...\(frame.maxY), masks \(masks), textBottom \(drawable.maxY): \(line)")
            }
        }
        return result
    }

    private func settle(_ window: UIWindow) async throws {
        for _ in 0..<5 {
            window.layoutIfNeeded()
            window.rootViewController?.view.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func find(_ view: UIView, _ identifier: String) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        return view.subviews.lazy.compactMap { self.find($0, identifier) }.first
    }
}
#endif
