#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

/// The Aa menu must not re-layout the page behind it on every touch: changes apply when OK is tapped.
@MainActor
final class ReaderSettingsApplyOnOKTests: XCTestCase {
    func testChangesReachThePageOnlyAfterOK() async throws {
        let id = "aa-apply-on-ok-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let body = String(repeating: "A readable line of the chapter.<br/>", count: 60)
        let payload = EbookFulltext(jobId: id, bookTitle: "Aa", bookAuthor: "Author", chapters: [
            .init(index: 1, name: "One", text: String(repeating: "A readable line of the chapter.\n", count: 60),
                  html: "<html><body><p>\(body)</p></body></html>", css: nil, charCount: nil, segments: nil),
        ])
        let source = try XCTUnwrap(LocalFulltextCache.storageURL(bookId: id))
        try PropertyListEncoder().encode(payload).write(to: source, options: .atomic)
        let player = AudioPlayer(resumeStore: ResumeStore(storage: UserDefaultsResumeStorage(defaults: defaults)))
        defer {
            player.stop()
            LocalFulltextCache.evict(bookId: id)
            ReaderProgressStore.evict(bookId: id)
            defaults.removePersistentDomain(forName: id)
        }
        let settings = AppSettings(defaults: defaults)
        let controller = BookOpenScreenController(
            book: BookEntity(id: id, title: "Aa", bookmark: Data([1]), displayFilename: "aa.epub", addedAt: Date()),
            library: LibraryStore(defaults: defaults, defaultsKey: "library.\(id)"),
            settings: settings,
            bookmarkStore: BookmarkStore(defaults: defaults, storageKey: "bookmarks.\(id)"),
            player: player, sessionDefaults: defaults)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }

        let textView = try XCTUnwrap(findTextView(controller.view))
        func pointSize() -> CGFloat {
            guard textView.attributedText.length > 0 else { return 0 }
            return (textView.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize ?? 0
        }
        try await wait("the chapter is on the page") { pointSize() > 0 && !controller.isLoadingBookContent }
        let before = pointSize()

        controller.perform(NSSelectorFromString("presentReaderSettings"))
        try await wait("the Aa menu is up") { controller.presentedViewController != nil }
        let navigation = try XCTUnwrap(controller.presentedViewController as? UINavigationController)
        let menu = try XCTUnwrap(navigation.topViewController as? ReaderSettingsScreenController)
        XCTAssertTrue(navigation.isModalInPresentation, "Only OK closes the menu")
        settings.readerFontSize = ReaderFontScale.maximumStep
        menu.onChange?()
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(pointSize(), before, "The page must not re-layout while the menu is open")

        menu.perform(NSSelectorFromString("doneTapped"))
        try await wait("OK applies the new size") { pointSize() > before }
        try await wait("the text fades back in") { textView.superview?.alpha == 1 && textView.alpha == 1 }
    }

    private func wait(_ what: String, until condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out: \(what)")
    }

    private func findTextView(_ view: UIView) -> UITextView? {
        if let found = view as? UITextView { return found }
        return view.subviews.lazy.compactMap { self.findTextView($0) }.first
    }
}
#endif
