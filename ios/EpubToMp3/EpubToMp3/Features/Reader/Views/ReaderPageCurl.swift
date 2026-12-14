#if os(iOS)
import UIKit

/// The Books page curl: a `UIPageViewController` over pictures of the reader's pages. It stays
/// hidden until a turn starts, so text selection, links and narration keep using the real text view.
@MainActor
final class ReaderPageCurl: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate,
    UIGestureRecognizerDelegate {
    /// A page the finger may turn to, and what commits the reader to it.
    struct Neighbor {
        let page: UIView
        let commit: () -> Void
    }

    /// The page on screen and its frame in the reader view, or nil when a finger must not curl now.
    var currentPage: () -> (page: UIView, frame: CGRect)? = { nil }
    var neighbor: (_ forward: Bool) -> Neighbor? = { _ in nil }

    let pageController = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                              options: [.spineLocation: UIPageViewController.SpineLocation.min.rawValue])
    private weak var host: UIView?
    private var offered: [ObjectIdentifier: () -> Void] = [:]
    private var ready: (forward: Bool, neighbor: Neighbor)?
    private var isTransitioning = false
    /// The picture covers the live text and blocks page turns, so it never outlives this.
    private static let settleLimit: UInt64 = 1_500_000_000
    private var expiry: Task<Void, Never>?
    /// What a tapped turn still owes its caller.
    private var turnCompletion: (() -> Void)?
    private weak var fingerPan: UIPanGestureRecognizer?

    init(host: UIView) {
        self.host = host
        super.init()
        pageController.dataSource = self
        pageController.delegate = self
        pageController.view.accessibilityIdentifier = "reader.pageCurl"
        // The finger starts on the text, so the curl's pan listens on the whole reader. Edge taps
        // stay with the reader's own tap recognizer.
        for recognizer in pageController.gestureRecognizers {
            guard let pan = recognizer as? UIPanGestureRecognizer else { recognizer.isEnabled = false; continue }
            pan.delegate = self
            pan.addTarget(self, action: #selector(panChanged(_:)))
            host.addGestureRecognizer(pan)
        }
    }

    /// True while a curl is on screen, so no other input may turn the page.
    var isTurning: Bool { pageController.viewIfLoaded?.superview != nil }

    /// The animated turn for taps, keys and buttons.
    func turn(from outgoing: UIView, to incoming: UIView, frame: CGRect, forward: Bool,
              completion: @escaping () -> Void) {
        fingerPan = nil
        present(outgoing, frame: frame)
        turnCompletion = completion
        pageController.setViewControllers([Self.sheet(incoming)], direction: forward ? .forward : .reverse,
                                          animated: true) { [weak self] _ in
            self?.finishTurn()
        }
    }

    /// Runs once per tapped turn: from UIKit, or from the expiry when UIKit drops the completion.
    private func finishTurn() {
        guard let completion = turnCompletion else { return }
        dismiss()
        completion()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.settleLimit)
            guard !Task.isCancelled, let self, self.isTurning else { return }
            switch self.fingerPan?.state {
            case .began, .changed: self.scheduleExpiry() // The finger still holds the sheet.
            default: self.turnCompletion == nil ? self.dismiss() : self.finishTurn()
            }
        }
    }

    private func present(_ page: UIView, frame: CGRect) {
        guard let host else { return }
        if pageController.parent == nil, let parent = host.next as? UIViewController {
            parent.addChild(pageController)
            host.addSubview(pageController.view)
            pageController.didMove(toParent: parent)
        }
        if pageController.view.superview == nil { host.addSubview(pageController.view) }
        host.bringSubviewToFront(pageController.view)
        pageController.view.frame = frame
        pageController.view.isUserInteractionEnabled = false
        pageController.setViewControllers([Self.sheet(page)], direction: .forward, animated: false)
        scheduleExpiry()
    }

    private func dismiss() {
        expiry?.cancel()
        turnCompletion = nil
        pageController.willMove(toParent: nil)
        pageController.view.removeFromSuperview()
        pageController.removeFromParent()
        offered = [:]
        ready = nil
        isTransitioning = false
    }

    @objc private func panChanged(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended || pan.state == .cancelled else { return }
        // The settle animation gets the whole limit from the moment the finger lifts.
        if isTurning { scheduleExpiry() }
        // UIKit reports no transition for a drag too short to start one.
        Task { [weak self] in
            guard let self, !self.isTransitioning else { return }
            self.dismiss()
        }
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            willTransitionTo pendingViewControllers: [UIViewController]) {
        isTransitioning = true
    }

    private static func sheet(_ page: UIView) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = page.backgroundColor
        page.frame = controller.view.bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.addSubview(page)
        return controller
    }

    private func offer(_ forward: Bool) -> UIViewController? {
        guard let neighbor = ready?.forward == forward ? ready?.neighbor : neighbor(forward) else { return nil }
        let controller = Self.sheet(neighbor.page)
        offered[ObjectIdentifier(controller)] = neighbor.commit
        return controller
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerBefore viewController: UIViewController) -> UIViewController? {
        offer(false)
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerAfter viewController: UIViewController) -> UIViewController? {
        offer(true)
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        // A finger let go before halfway turns the sheet back and commits nothing.
        if completed, let shown = pageViewController.viewControllers?.first {
            offered[ObjectIdentifier(shown)]?()
        }
        dismiss()
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard !isTurning, let pan = gestureRecognizer as? UIPanGestureRecognizer, let host else { return false }
        let velocity = pan.velocity(in: host)
        guard abs(velocity.x) > abs(velocity.y), let current = currentPage() else { return false }
        let forward = velocity.x < 0
        guard let next = neighbor(forward) else { return false }
        ready = (forward, next)
        fingerPan = pan
        present(current.page, frame: current.frame)
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer.view is UIScrollView
    }
}
#endif
