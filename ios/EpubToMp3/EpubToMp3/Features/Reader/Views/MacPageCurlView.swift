#if os(macOS)
import AppKit

/// Hands trackpad scroll gestures to the reader before they scroll; returning true consumes the event.
final class MacReaderScrollView: NSScrollView {
    var onSwipe: ((CGFloat, CGFloat, NSEvent.Phase, NSEvent.Phase) -> Bool)?

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas,
           onSwipe?(event.scrollingDeltaX, event.scrollingDeltaY, event.phase, event.momentumPhase) == true { return }
        super.scrollWheel(with: event)
    }
}

/// One horizontal two-finger swipe. `overlay` is nil at a chapter edge, where the release turns the page.
struct MacPageSwipe {
    let forward: Bool
    let target: CGFloat?
    let overlay: PageCurlView?
    var travel: CGFloat = 0
}
#endif
