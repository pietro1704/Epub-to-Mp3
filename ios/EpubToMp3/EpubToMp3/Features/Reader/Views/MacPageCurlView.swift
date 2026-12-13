#if os(macOS)
import AppKit
import CoreImage

/// The Books page curl for AppKit, which has no curling page controller. A forward turn peels the
/// outgoing sheet off its right edge toward the spine; a backward turn lays the previous sheet back.
struct MacPageCurlFrames {
    let outgoing: CGImage
    let incoming: CGImage
    let forward: Bool

    private static let context = CIContext()

    /// `progress` runs from 0 (the outgoing page) to 1 (the incoming page), so a pointer can drive it.
    func image(at progress: CGFloat) -> CGImage? {
        let progress = min(max(progress, 0), 1)
        let sheet = CIImage(cgImage: forward ? outgoing : incoming)
        let under = CIImage(cgImage: forward ? incoming : outgoing)
        if progress <= 0 || progress >= 1 {
            return progress <= 0 ? outgoing : incoming
        }
        let extent = sheet.extent
        let paper = sheet.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.15, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0.15, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.15, w: 0),
            "inputBiasVector": CIVector(x: 0.8, y: 0.8, z: 0.8, w: 0),
        ])
        let curl = CIFilter(name: "CIPageCurlWithShadowTransition", parameters: [
            kCIInputImageKey: sheet,
            kCIInputTargetImageKey: under,
            "inputBacksideImage": paper,
            "inputExtent": CIVector(cgRect: extent),
            kCIInputTimeKey: forward ? progress : 1 - progress,
            kCIInputAngleKey: CGFloat.pi,
            kCIInputRadiusKey: extent.width / 8,
        ])
        guard let output = curl?.outputImage else { return nil }
        return Self.context.createCGImage(output, from: extent)
    }
}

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
    private let frames: MacPageCurlFrames
    private var timer: Timer?
    private(set) var progress: CGFloat = 0

    init(frame: NSRect, frames: MacPageCurlFrames) {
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
