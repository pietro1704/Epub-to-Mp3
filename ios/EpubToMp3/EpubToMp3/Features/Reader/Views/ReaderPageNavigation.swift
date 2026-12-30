#if os(iOS)
import UIKit

/// Owns the native page animation and its overlapping-input lifetime.
/// Canonical offsets remain decisions of ReaderPaginatedTextLayout.
@MainActor
final class ReaderPageNavigation {
    private let view: UIView
    private let scrollView: UIScrollView
    private let pageUnderflowGuard: UIView
    private let pageOverflowGuard: UIView
    private let settings: AppSettings
    private let beforeSnapshot: () -> Void
    /// Prevents overlapping page renders/snapshots when the user taps the
    /// reader edges repeatedly while a page transition is still running.
    private var isPageTransitioning = false
    private(set) lazy var curl = ReaderPageCurl(host: view)

    /// The sheet a finger is holding. The reader does not move until the release turns it.
    private var held: (curl: PageCurlView, forward: Bool, target: CGPoint)?

    init(view: UIView, scrollView: UIScrollView, pageUnderflowGuard: UIView,
         pageOverflowGuard: UIView, settings: AppSettings, beforeSnapshot: @escaping () -> Void) {
        self.view = view
        self.scrollView = scrollView
        self.pageUnderflowGuard = pageUnderflowGuard
        self.pageOverflowGuard = pageOverflowGuard
        self.settings = settings
        self.beforeSnapshot = beforeSnapshot
    }

    func begin() -> Bool {
        guard !isPageTransitioning else { return false }
        isPageTransitioning = true
        return true
    }

    func settle() { isPageTransitioning = false }

    var motionAllowed: Bool {
        !UIAccessibility.isReduceMotionEnabled
            && !ProcessInfo.processInfo.arguments.contains("-uiTestReduceMotion")
    }

#if DEBUG
    /// Finger drags that picked up the page and curled it under the finger, read by the UI tests' state probe.
    private(set) static var debugCurlDrags = 0
    private(set) static var debugLastRelease = ""
#endif

    /// Moves the held sheet with the finger; `target` is asked once, for the neighbouring page.
    /// False when nothing can be held, so the release is an ordinary swipe.
    func drag(translation: CGPoint, target: (_ forward: Bool) -> CGPoint?) -> Bool {
        if held == nil {
            let forward = translation.x < 0
            guard settings.pageTurnStyle == .flip, motionAllowed, abs(translation.x) > abs(translation.y),
                  let offset = target(forward), begin() else { return false }
            let current = scrollView.contentOffset
            guard let outgoing = renderPage() else { settle(); return false }
            // Drawn and put back within one run loop turn, so the screen never shows the move.
            scrollView.setContentOffset(offset, animated: false)
            let incoming = renderPage()
            scrollView.setContentOffset(current, animated: false)
            beforeSnapshot()
            guard let incoming else { settle(); return false }
            let sheet = PageCurlView(frame: scrollView.convert(scrollView.bounds, to: view),
                                     frames: PageCurlFrames(outgoing: outgoing, incoming: incoming, forward: forward))
            sheet.accessibilityIdentifier = "reader.pageCurl"
            view.addSubview(sheet)
            held = (sheet, forward, offset)
#if DEBUG
            Self.debugCurlDrags += 1
#endif
        }
        guard let held else { return false }
        held.curl.show(PageCurlSwipe.progress(travel: held.forward ? -translation.x : translation.x,
                                              width: held.curl.bounds.width))
        return true
    }

    /// Ends a held drag. Nil when no sheet was held; true when it turned and the offset moved.
    func release(cancelled: Bool) -> Bool? {
        guard let held else { return nil }
        self.held = nil
        let turns = PageCurlSwipe.turns(at: held.curl.progress, cancelled: cancelled)
#if DEBUG
        Self.debugLastRelease = "turns=\(turns) cancelled=\(cancelled) progress=\(Int(held.curl.progress * 100))"
#endif
        if turns { scrollView.setContentOffset(held.target, animated: false) }
        held.curl.finish(toward: turns ? 1 : 0, duration: PageTurnTiming.release)
        settle()
        return turns
    }

    private func renderPage() -> CGImage? {
        beforeSnapshot()
        scrollView.layoutIfNeeded()
        let viewport = scrollView.convert(scrollView.bounds, to: view)
        return UIGraphicsImageRenderer(size: viewport.size).image { context in
            (scrollView.backgroundColor ?? view.backgroundColor ?? .systemBackground).setFill()
            context.fill(CGRect(origin: .zero, size: viewport.size))
            scrollView.drawHierarchy(in: CGRect(origin: .zero, size: viewport.size), afterScreenUpdates: true)
            for mask in [pageUnderflowGuard, pageOverflowGuard] where !mask.isHidden {
                mask.backgroundColor?.setFill()
                context.fill(mask.frame.offsetBy(dx: -viewport.minX, dy: -viewport.minY))
            }
        }.cgImage
    }

    func setPageOffset(_ offset: CGPoint, forward: Bool, outgoingPage: UIView?) {
        guard motionAllowed else {
            scrollView.setContentOffset(offset, animated: false)
            isPageTransitioning = false
            return
        }
        switch settings.pageTurnStyle {
        case .none:
            scrollView.setContentOffset(offset, animated: false)
            isPageTransitioning = false
        case .slide:
            // Paginated mode is a page transition, not a vertical scroll.
            // Keep the scroll view as a layout container, move its offset
            // synchronously, and animate a snapshot horizontally. This also
            // prevents UIKit from exposing the intermediate vertical offset
            // when the reader is opened with everything else hidden.
            let frame = scrollView.convert(scrollView.bounds, to: view)
            scrollView.setContentOffset(offset, animated: false)
            guard let oldPage = outgoingPage else {
                isPageTransitioning = false
                return
            }
            oldPage.frame = frame
            view.addSubview(oldPage)
            scrollView.transform = CGAffineTransform(translationX: forward ? frame.width : -frame.width, y: 0)
            UIView.animate(withDuration: PageTurnTiming.turn, delay: 0,
                           options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
                oldPage.transform = CGAffineTransform(translationX: forward ? -frame.width : frame.width, y: 0)
                self.scrollView.transform = .identity
            } completion: { _ in
                oldPage.removeFromSuperview()
                self.isPageTransitioning = false
            }
        case .flip:
            let frame = scrollView.convert(scrollView.bounds, to: view)
            scrollView.setContentOffset(offset, animated: false)
            scrollView.layoutIfNeeded()
            guard let outgoingPage, let incoming = snapshotReaderPage(afterScreenUpdates: true) else {
                isPageTransitioning = false
                return
            }
            curl.turn(from: outgoingPage, to: incoming, frame: frame, forward: forward) { [weak self] in
                self?.isPageTransitioning = false
            }
        }
    }

    /// Edge masks live outside the scroll view. Carry them with its snapshot
    /// so a raw offset restored by a chrome transition cannot expose half a glyph.
    func snapshotReaderPage(afterScreenUpdates: Bool) -> UIView? {
        beforeSnapshot()
        guard let surface = scrollView.snapshotView(afterScreenUpdates: afterScreenUpdates) else { return nil }
        let viewport = scrollView.convert(scrollView.bounds, to: view)
        let page = UIView(frame: CGRect(origin: .zero, size: viewport.size))
        page.backgroundColor = scrollView.backgroundColor
        page.clipsToBounds = true
        surface.frame = page.bounds
        page.addSubview(surface)
        for mask in [pageUnderflowGuard, pageOverflowGuard] where !mask.isHidden {
            let cover = UIView(frame: mask.frame.offsetBy(dx: -viewport.minX, dy: -viewport.minY))
            cover.backgroundColor = mask.backgroundColor
            page.addSubview(cover)
        }
        return page
    }

}
#endif
