#if os(macOS)
import AppKit

/// A drop target for waiting entries. Rust owns their ordering within the queue.
final class MacConversionQueueRow: NSStackView {
    private let position: Int?
    private let queueID: ObjectIdentifier
    private let move: (String, Int) -> Void

    init(views: [NSView], position: Int?, queueID: ObjectIdentifier, move: @escaping (String, Int) -> Void) {
        self.position = position
        self.queueID = queueID
        self.move = move
        super.init(frame: .zero)
        for view in views { addArrangedSubview(view) }
        if position != nil { registerForDraggedTypes([.string]) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard position != nil, let source = sender.draggingSource as? MacConversionQueueDragHandle,
              source.queueID == queueID else { return [] }
        return .move
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let position, let source = sender.draggingSource as? MacConversionQueueDragHandle,
              source.queueID == queueID else { return false }
        move(source.entryID, position)
        return true
    }
}

final class MacConversionQueueDragHandle: NSImageView, NSDraggingSource {
    let entryID: String
    let queueID: ObjectIdentifier

    init(entryID: String, queueID: ObjectIdentifier) {
        self.entryID = entryID
        self.queueID = queueID
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)
        setAccessibilityIdentifier("convert.queue.reorder." + entryID)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let image else { return }
        let item = NSDraggingItem(pasteboardWriter: entryID as NSString)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
}
#endif
