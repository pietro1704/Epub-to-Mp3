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
    let overlay: MacPageCurlView?
    var travel: CGFloat = 0
}

/// Draws one curl over the committed destination; clicks reach the reader underneath.
final class MacPageCurlView: NSView {
    private let frames: PageCurlFrames
    private var timer: Timer?
    private(set) var progress: CGFloat = 0

    init(frame: NSRect, frames: PageCurlFrames) {
        self.frames = frames
        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resize
        show(0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ progress: CGFloat) {
        self.progress = progress
        layer?.contents = frames.image(at: progress)
    }

    /// Plays the rest of the turn, or back to the start, and removes the view.
    func finish(toward target: CGFloat = 1, duration: TimeInterval = 0.45) {
        let start = CACurrentMediaTime()
        let from = progress
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let time = min(1, (CACurrentMediaTime() - start) / duration)
                self.show(from + (target - from) * CGFloat(time * time * (3 - 2 * time)))
                if time >= 1 { self.removeFromSuperview() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func removeFromSuperview() {
        timer?.invalidate()
        timer = nil
        super.removeFromSuperview()
    }
}
#endif
