#if os(iOS)
import UIKit

/// The Books page curl: a `UIPageViewController` over pictures of the reader's pages, shown only while
/// a turn animates. A finger swipe is the reader's own pan: driving the curl with UIKit's recognizers,
/// moved onto the reader view, swallowed every swipe on the device.
@MainActor
final class ReaderPageCurl {
    let pageController = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                              options: [.spineLocation: UIPageViewController.SpineLocation.min.rawValue])
    private weak var host: UIView?
    /// The picture covers the live text and blocks page turns, so it never outlives this.
    private static let settleLimit: UInt64 = 1_500_000_000
    private var expiry: Task<Void, Never>?
    /// What a turn still owes its caller.
    private var turnCompletion: (() -> Void)?

    init(host: UIView) {
        self.host = host
        pageController.view.accessibilityIdentifier = "reader.pageCurl"
        pageController.view.layer.speed = PageTurnTiming.systemCurlSpeed
    }

    /// True while a curl is on screen, so no other input may turn the page.
    var isTurning: Bool { pageController.viewIfLoaded?.superview != nil }

#if DEBUG
    /// Turns that went through the system curl and its `UIPageViewController.TransitionStyle` (0 = `.pageCurl`),
    /// read by the UI tests' state probe.
    private(set) static var debugTurns = 0
    private(set) static var debugStyle = -1
#endif

    /// The animated turn for swipes, taps, keys and buttons.
    func turn(from outgoing: UIView, to incoming: UIView, frame: CGRect, forward: Bool,
              completion: @escaping () -> Void) {
#if DEBUG
        Self.debugTurns += 1
        Self.debugStyle = pageController.transitionStyle.rawValue
#endif
        present(outgoing, frame: frame)
        turnCompletion = completion
        pageController.setViewControllers([Self.sheet(incoming)], direction: forward ? .forward : .reverse,
                                          animated: true) { [weak self] _ in
            self?.finishTurn()
        }
    }

    /// Runs once per turn: from UIKit, or from the expiry when UIKit drops the completion.
    private func finishTurn() {
        guard let completion = turnCompletion else { return }
        dismiss()
        completion()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.settleLimit)
            guard !Task.isCancelled else { return }
            self?.finishTurn()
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
    }

    private static func sheet(_ page: UIView) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = page.backgroundColor
        page.frame = controller.view.bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.addSubview(page)
        return controller
    }
}
#endif
