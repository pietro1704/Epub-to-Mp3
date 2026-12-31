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

    /// IOS-READER-FROZEN-TOP-REGION: a turn UIKit never completes must not leave the page picture over the text.
    func testCurlPictureLeavesEvenWhenUIKitDropsTheCompletion() async throws {
        // A host outside any view controller: UIKit never gets to animate the curl.
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let curl = ReaderPageCurl(host: host)
        var completions = 0

        curl.turn(from: UIView(), to: UIView(), frame: host.bounds, forward: true) { completions += 1 }
        let deadline = Date().addingTimeInterval(5)
        while curl.isTurning, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }

        XCTAssertFalse(curl.isTurning, "the picture froze the page and blocked every later turn")
        XCTAssertNil(curl.pageController.view.superview)
        XCTAssertEqual(completions, 1)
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

    /// SLOW-PAGE-TURN: every style lets the next turn start sooner. The system curl is measured against
    /// UIKit's own in the same run, so the runner's speed does not decide the result.
    func testPageTurnsAreQuick() async throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled)
        let suite = "reader-page-speed-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let animationsWereEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(true)
        // Without the app's scene nothing is drawn, and every animation ends at once.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
            UIView.setAnimationsEnabled(animationsWereEnabled)
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        let scroll = UIScrollView(frame: root.view.bounds)
        scroll.contentSize = CGSize(width: 320, height: 1200)
        root.view.addSubview(scroll)
        let navigation = ReaderPageNavigation(view: root.view, scrollView: scroll,
            pageUnderflowGuard: UIView(), pageOverflowGuard: UIView(), settings: settings, beforeSnapshot: {})

        /// Three turns. The middle one says whether the turn animated, whatever a busy runner or a turn UIKit
        /// skipped did to the others; the quickest animated one says how fast it can be, which a busy runner
        /// cannot change.
        @MainActor func measure(_ name: String, _ turn: @MainActor () async throws -> TimeInterval
        ) async throws -> (middle: TimeInterval, quickest: TimeInterval) {
            var times: [TimeInterval] = []
            for _ in 0..<3 {
                times.append(try await turn())
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            print("SLOW-PAGE-TURN \(name) \(times)")
            let sorted = times.sorted()
            return (sorted[1], sorted.first { $0 > 0.05 } ?? sorted[1])
        }
        @MainActor func readerTurn() async throws -> TimeInterval {
            XCTAssertTrue(navigation.begin())
            let start = CACurrentMediaTime()
            navigation.setPageOffset(CGPoint(x: 0, y: 400), forward: true, outgoingPage: UIView())
            while !navigation.begin(), CACurrentMediaTime() - start < 3 {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            navigation.settle()
            return CACurrentMediaTime() - start
        }
        let system = try await measure("system") {
            let pages = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal)
            root.addChild(pages)
            pages.view.frame = root.view.bounds
            root.view.addSubview(pages.view)
            pages.didMove(toParent: root)
            defer { pages.view.removeFromSuperview(); pages.removeFromParent() }
            pages.setViewControllers([UIViewController()], direction: .forward, animated: false)
            pages.view.layoutIfNeeded()
            try await Task.sleep(nanoseconds: 100_000_000)
            var ended = false
            let start = CACurrentMediaTime()
            pages.setViewControllers([UIViewController()], direction: .forward, animated: true) { _ in ended = true }
            while !ended, CACurrentMediaTime() - start < 3 { try await Task.sleep(nanoseconds: 5_000_000) }
            XCTAssertTrue(ended, "the reference curl must end")
            return CACurrentMediaTime() - start
        }

        settings.pageTurnStyle = .flip
        let flip = try await measure("flip", readerTurn)
        settings.pageTurnStyle = .slide
        let slide = try await measure("slide", readerTurn)
        XCTAssertGreaterThan(system.middle, 0.15, "the reference curl did not animate, so it measures nothing")
        XCTAssertGreaterThan(flip.middle, 0.05, "the curl did not animate")
        XCTAssertGreaterThan(slide.middle, 0.05, "the slide did not animate")
        XCTAssertLessThan(flip.quickest, system.middle * 0.75, "the curl must be quicker than the system's")
        XCTAssertLessThan(slide.quickest, 0.32, "the slide must be quick")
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
