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

    init(view: UIView, scrollView: UIScrollView, pageUnderflowGuard: UIView,
         pageOverflowGuard: UIView, settings: AppSettings, beforeSnapshot: @escaping () -> Void) {
        self.view = view
        self.scrollView = scrollView
        self.pageUnderflowGuard = pageUnderflowGuard
        self.pageOverflowGuard = pageOverflowGuard
        self.settings = settings
        self.beforeSnapshot = beforeSnapshot
    }

    /// Curl on, and motion allowed: the finger may drag the sheet.
    var curlsUnderTheFinger: Bool {
        settings.pageTurnStyle == .flip && !UIAccessibility.isReduceMotionEnabled
            && !ProcessInfo.processInfo.arguments.contains("-uiTestReduceMotion")
    }

    func begin() -> Bool {
        guard !isPageTransitioning else { return false }
        isPageTransitioning = true
        return true
    }

    func settle() { isPageTransitioning = false }

    func setPageOffset(_ offset: CGPoint, forward: Bool, outgoingPage: UIView?) {
        guard !UIAccessibility.isReduceMotionEnabled,
              !ProcessInfo.processInfo.arguments.contains("-uiTestReduceMotion") else {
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
            UIView.animate(withDuration: 0.35, delay: 0,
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
