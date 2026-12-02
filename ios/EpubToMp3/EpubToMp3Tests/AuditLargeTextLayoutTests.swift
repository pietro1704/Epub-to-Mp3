#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

@MainActor
final class AuditLargeTextLayoutTests: XCTestCase {
    func testAccessibilityTabAccessoryKeepsTextInsideItsCompactSurface() async throws {
        let host = UIViewController()
        let child = UIViewController()
        let mini = MiniPlayerBarUIKitView(usesSystemManagedBottomInset: true)
        child.view = mini
        host.addChild(child)
        host.view.addSubview(mini)
        child.didMove(toParent: host)
        let (window, restoreWindow) = makeTestWindow(size: CGSize(width: 320, height: 568), rootViewController: host)
        defer { restoreWindow() }
        _ = window
        applyContentSizeCategory(.accessibilityExtraExtraExtraLarge, to: child, in: host)
        await Task.yield()
        XCTAssertEqual(mini.traitCollection.preferredContentSizeCategory, .accessibilityExtraExtraExtraLarge)
        mini.frame = CGRect(x: 0, y: 0, width: 320, height: 60)
        mini.layoutIfNeeded()
        XCTAssertEqual(mini.intrinsicContentSize.height, 60, accuracy: 0.5)
        let title = try XCTUnwrap(descendants(mini).compactMap { $0 as? UILabel }
            .first { $0.accessibilityIdentifier == "miniPlayer.chapterTitle" })
        XCTAssertEqual(title.numberOfLines, 2)
        XCTAssertGreaterThan(title.font.pointSize, 15, "The title must still respond to larger text")
        XCTAssertLessThanOrEqual(title.font.lineHeight * CGFloat(title.numberOfLines), mini.bounds.height - 6)
    }

    func testMiniPlayerKeepsPrimaryActionsReachableAcrossTextSizeChanges() async throws {
        let host = UIViewController()
        let child = UIViewController()
        let mini = MiniPlayerBarUIKitView()
        child.view = mini
        host.addChild(child)
        host.view.addSubview(mini)
        child.didMove(toParent: host)
        let (window, restoreWindow) = makeTestWindow(size: CGSize(width: 320, height: 568), rootViewController: host)
        defer { restoreWindow() }
        _ = window
        for category: UIContentSizeCategory in [.large, .accessibilityExtraExtraExtraLarge, .large] {
            applyContentSizeCategory(category, to: child, in: host)
            await Task.yield()
            XCTAssertEqual(mini.traitCollection.preferredContentSizeCategory, category)
            mini.frame = CGRect(x: 0, y: 0, width: 320, height: mini.intrinsicContentSize.height)
            mini.layoutIfNeeded()
            let controls = descendants(mini).compactMap { $0 as? UIButton }
            let play = try XCTUnwrap(controls.first { $0.accessibilityIdentifier == "miniPlayer.playPause" })
            XCTAssertFalse(play.isHidden)
            XCTAssertGreaterThanOrEqual(play.bounds.height, 44)
            XCTAssertGreaterThanOrEqual(play.bounds.width, 44)
            XCTAssertLessThanOrEqual(mini.intrinsicContentSize.height, MiniPlayerLayoutMetrics.maximumOverlayHeight)
            for identifier in ["miniPlayer.previous", "miniPlayer.next", "miniPlayer.rate"] {
                XCTAssertEqual(controls.first { $0.accessibilityIdentifier == identifier }?.isHidden,
                    category.isAccessibilityCategory)
            }
            let open = try XCTUnwrap(controls.first { $0.accessibilityIdentifier == "miniPlayer.open" })
            XCTAssertFalse(open.isHidden)
            XCTAssertEqual(open.accessibilityLabel, L10n.string("player.openFullPlayer"))
        }
    }

    func testAccessibilityLibraryWrapsTheFullBookIdentityAndRestoresGrid() async throws {
        let viewport = CGRect(x: 0, y: 0, width: 390, height: 844)
        let controller = LibraryGridController(metrics: .init())
        let host = UIViewController()
        host.addChild(controller)
        controller.view.autoresizingMask = []
        controller.view.frame = viewport
        host.view.addSubview(controller.view)
        controller.didMove(toParent: host)
        let (window, restoreWindow) = makeTestWindow(size: viewport.size, rootViewController: host)
        defer { restoreWindow() }
        _ = window
        let books = (0..<2).map { BookEntity(id: "audit-\($0)", title: "Piper Live Portuguese with a complete readable title",
            author: "Author with a complete name", bookmark: Data(), displayFilename: "test.epub", addedAt: .distantPast) }
        controller.apply(model: LibraryGridModel(books: books), animated: false)
        await Task.yield()
        for category: UIContentSizeCategory in [.accessibilityExtraExtraExtraLarge, .large, .accessibilityExtraExtraExtraLarge] {
            applyContentSizeCategory(category, to: controller, in: host)
            await Task.yield()
            XCTAssertEqual(controller.traitCollection.preferredContentSizeCategory, category)
            XCTAssertEqual(controller.collectionView.traitCollection.preferredContentSizeCategory, category)
            controller.view.frame = viewport
            controller.collectionView.frame = controller.view.bounds
            controller.collectionView.collectionViewLayout.invalidateLayout()
            controller.collectionView.layoutIfNeeded()
            let cell = try XCTUnwrap(controller.collectionView.cellForItem(at: IndexPath(item: 0, section: 0)))
            cell.layoutIfNeeded()
            if category.isAccessibilityCategory {
                XCTAssertEqual(cell.bounds.width, 350, accuracy: 1)
                for label in descendants(cell).compactMap({ $0 as? UILabel }) where !label.isHidden {
                    XCTAssertEqual(label.numberOfLines, 0)
                    let height = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
                    XCTAssertGreaterThanOrEqual(label.bounds.height, height - 1)
                }
            } else { XCTAssertLessThan(cell.bounds.width, 200) }
        }
    }

    private func makeTestWindow(
        size: CGSize,
        rootViewController: UIViewController
    ) -> (UIWindow, @MainActor () -> Void) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let previousWindow = scene?.windows.first(where: \.isKeyWindow)
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(origin: .zero, size: size))
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = rootViewController
        window.makeKeyAndVisible()
        return (window, {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        })
    }

    private func applyContentSizeCategory(
        _ category: UIContentSizeCategory,
        to child: UIViewController,
        in host: UIViewController
    ) {
        if #available(iOS 17.0, *) {
            child.traitOverrides.preferredContentSizeCategory = category
            child.updateTraitsIfNeeded()
            for view in descendants(child.view) {
                view.updateTraitsIfNeeded()
            }
        } else {
            host.setOverrideTraitCollection(
                UITraitCollection(preferredContentSizeCategory: category),
                forChild: child
            )
        }
        host.view.layoutIfNeeded()
        child.view.layoutIfNeeded()
    }

    private func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
}
#endif
