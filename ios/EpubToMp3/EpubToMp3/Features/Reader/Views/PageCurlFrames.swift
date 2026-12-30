import CoreImage
import QuartzCore
#if os(macOS)
import AppKit
typealias PlatformView = NSView
#else
import UIKit
typealias PlatformView = UIView
#endif

/// One finger (or two on a trackpad) pulling a sheet sideways; releasing past a third of the page turns it.
enum PageCurlSwipe {
    static func progress(travel: CGFloat, width: CGFloat) -> CGFloat { min(1, max(0, travel) / max(1, width)) }
    static func turns(at progress: CGFloat, cancelled: Bool) -> Bool { !cancelled && progress > 0.3 }
}

/// How long the page moves, on every Apple reader. Flutter mirrors these in `PageTurnTiming`.
enum PageTurnTiming {
    /// A whole turn, from a tap, a key or a swipe.
    static let turn: TimeInterval = 0.2
    /// The rest of the way after the finger lets the sheet go.
    static let release: TimeInterval = 0.14
    /// UIKit's own curl has no duration, only a layer speed.
    static let systemCurlSpeed: Float = 2
}

/// Where one page turn goes: to the neighbouring chapter from an edge of this one, else within it.
enum PageTurn: Equatable {
    case withinChapter
    case chapter(Int)

    static func target(forward: Bool, atChapterStart: Bool, atChapterEnd: Bool,
                       chapter: Int, chapterCount: Int) -> PageTurn {
        if forward, atChapterEnd, chapter + 1 < chapterCount { return .chapter(chapter + 1) }
        if !forward, atChapterStart, chapter > 0 { return .chapter(chapter - 1) }
        return .withinChapter
    }
}

/// The frames of the Books page curl, shared by every Apple reader. A forward turn peels the
/// outgoing sheet off its right edge toward the spine; a backward turn lays the previous sheet back.
struct PageCurlFrames {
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
        // Its back is the same page showing through, faded into the page colour (the corner
        // pixel), so a dark theme never turns over white paper.
        let color = sheet.cropped(to: CGRect(x: extent.minX, y: extent.minY, width: 1, height: 1))
            .clampedToExtent().cropped(to: extent)
        let paper = sheet.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: color,
            kCIInputTimeKey: 0.7,
        ]).cropped(to: extent)
        // The shadow filter also paints a bright glint on the back, which turns a dark page grey.
        // A dark page has no visible shadow anyway, so it curls without either.
        var pixel = [UInt8](repeating: 0, count: 4)
        Self.context.render(color, toBitmap: &pixel, rowBytes: 4,
                            bounds: CGRect(x: extent.minX, y: extent.minY, width: 1, height: 1),
                            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let dark = Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2]) < 3 * 96
        var parameters: [String: Any] = [
            kCIInputImageKey: sheet,
            kCIInputTargetImageKey: under,
            "inputBacksideImage": paper,
            "inputExtent": CIVector(cgRect: extent),
            kCIInputTimeKey: forward ? progress : 1 - progress,
            kCIInputAngleKey: CGFloat.pi,
            kCIInputRadiusKey: extent.width / 8,
        ]
        if dark { parameters["inputShadingImage"] = CIImage(color: .clear).cropped(to: extent) }
        let curl = CIFilter(name: dark ? "CIPageCurlTransition" : "CIPageCurlWithShadowTransition",
                            parameters: parameters)
        guard let output = curl?.outputImage else { return nil }
        return Self.context.createCGImage(output, from: extent)
    }
}

/// Draws one curl over the committed destination; clicks reach the reader underneath.
final class PageCurlView: PlatformView {
    private let frames: PageCurlFrames
    private var timer: Timer?
    private(set) var progress: CGFloat = 0

    init(frame: CGRect, frames: PageCurlFrames) {
        self.frames = frames
        super.init(frame: frame)
        #if os(macOS)
        wantsLayer = true
        layer?.contentsGravity = .resize
        #else
        isUserInteractionEnabled = false
        #endif
        show(0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    #if os(macOS)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    func show(_ progress: CGFloat) {
        self.progress = progress
        let surface: CALayer? = layer // optional on AppKit only
        surface?.contents = frames.image(at: progress)
    }

    /// Plays the rest of the turn, or back to the start, and removes the view.
    func finish(toward target: CGFloat = 1, duration: TimeInterval = PageTurnTiming.turn) {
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
