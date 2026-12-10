#if os(macOS)
import AppKit
import PDFKit

/// Clips the sliding pages and lets every click reach the reader underneath.
final class MacPageSlideView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Paints the page background itself, so cached page snapshots include it.
final class MacReaderPageMaskView: NSView {
    var color = NSColor.clear {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.intersection(dirtyRect).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif
