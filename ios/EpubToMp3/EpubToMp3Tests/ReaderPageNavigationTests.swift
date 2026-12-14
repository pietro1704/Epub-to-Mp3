#if os(iOS)
import UIKit
import XCTest
@testable import EpubToMp3

@MainActor
final class ReaderPageNavigationTests: XCTestCase {
    func testTransitionSerializesInputUntilTheRequestedOffsetIsCommitted() throws {
        let suite = "reader-page-navigation-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.pageTurnStyle = .none
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let scroll = UIScrollView(frame: host.bounds)
        scroll.contentSize = CGSize(width: 320, height: 1200)
        host.addSubview(scroll)
        let navigation = ReaderPageNavigation(view: host, scrollView: scroll,
            pageUnderflowGuard: UIView(), pageOverflowGuard: UIView(), settings: settings,
            beforeSnapshot: {})

        XCTAssertTrue(navigation.begin())
        XCTAssertFalse(navigation.begin(), "Repeated input cannot overlap an active page turn")
        navigation.setPageOffset(CGPoint(x: 0, y: 400), forward: true, outgoingPage: nil)
        XCTAssertEqual(scroll.contentOffset, CGPoint(x: 0, y: 400))
        XCTAssertEqual(scroll.transform, .identity, "Page turns must not animate vertical scrolling")
        XCTAssertTrue(navigation.begin(), "Committing the destination releases the next turn")
        navigation.settle()
    }

    /// IOS-READER-FROZEN-TOP-REGION: a pan UIKit never ends must not leave the page picture over the text.
    func testCurlPictureLeavesWhenUIKitNeverEndsThePan() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let host = UIView(frame: window.bounds)
        window.addSubview(host)
        window.isHidden = false
        defer { window.isHidden = true }
        let curl = ReaderPageCurl(host: host)
        curl.currentPage = { (UIView(), CGRect(x: 0, y: 0, width: 320, height: 300)) }
        curl.neighbor = { _ in .init(page: UIView(), commit: {}) }

        XCTAssertTrue(curl.gestureRecognizerShouldBegin(LeftwardPan()))
        XCTAssertTrue(curl.isTurning)
        let deadline = Date().addingTimeInterval(5)
        while curl.isTurning, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }

        XCTAssertFalse(curl.isTurning, "the picture froze the page and blocked every later turn")
        XCTAssertNil(curl.pageController.view.superview)
    }

    private final class LeftwardPan: UIPanGestureRecognizer {
        override func velocity(in view: UIView?) -> CGPoint { CGPoint(x: -500, y: 0) }
    }

    /// PAGE-TURN-NATIVE-CURL: Flip is the system page curl, in both directions.
    func testFlipTurnsWithTheSystemPageCurl() throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled)
        let suite = "reader-page-curl-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.pageTurnStyle = .flip
        for forward in [true, false] {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
            let host = UIView(frame: window.bounds)
            let scroll = UIScrollView(frame: host.bounds)
            scroll.contentSize = CGSize(width: 320, height: 1200)
            host.addSubview(scroll)
            window.addSubview(host)
            window.isHidden = false
            let navigation = ReaderPageNavigation(view: host, scrollView: scroll,
                pageUnderflowGuard: UIView(), pageOverflowGuard: UIView(), settings: settings,
                beforeSnapshot: {})

            XCTAssertTrue(navigation.begin())
            navigation.setPageOffset(CGPoint(x: 0, y: 400), forward: forward, outgoingPage: UIView())

            XCTAssertEqual(scroll.contentOffset.y, 400, "the destination is committed before the sheet moves")
            XCTAssertEqual(navigation.curl.pageController.transitionStyle, .pageCurl)
            XCTAssertTrue(navigation.curl.pageController.view.superview === host)
            XCTAssertTrue(navigation.curl.isTurning)
        }
    }

    func testUnavailableSnapshotStillCommitsTheDestinationAndReleasesInput() throws {
        let suite = "reader-page-snapshot-failure-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.pageTurnStyle = .flip
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let scroll = UIScrollView(frame: host.bounds)
        scroll.contentSize = CGSize(width: 320, height: 1200)
        host.addSubview(scroll)
        let navigation = ReaderPageNavigation(view: host, scrollView: scroll,
            pageUnderflowGuard: UIView(), pageOverflowGuard: UIView(), settings: settings,
            beforeSnapshot: {})

        XCTAssertTrue(navigation.begin())
        navigation.setPageOffset(CGPoint(x: 0, y: 800), forward: false, outgoingPage: nil)
        XCTAssertEqual(scroll.contentOffset, CGPoint(x: 0, y: 800))
        XCTAssertTrue(navigation.begin(), "A missing snapshot must not leave the reader input locked")
        navigation.settle()
    }
}
#endif
