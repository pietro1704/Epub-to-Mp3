#if os(macOS)
import AppKit

/// The scrolling note text inside the Mac note sheet: as tall as the text plus padding,
/// capped at 60 % of the window, scrolling beyond that (same rule as the iPhone sheet).
@MainActor
enum MacReaderNoteAccessory {
    static let width: CGFloat = 420

    static func makeScrollView(text: String, containerHeight: CGFloat) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let font = NSFont.preferredFont(forTextStyle: .body)
        let inset = NSSize(width: 8, height: ReaderNoteSheetSizing.verticalPadding)
        if let textView = scroll.documentView as? NSTextView {
            textView.string = text
            textView.isEditable = false
            textView.drawsBackground = false
            textView.font = font
            textView.textContainerInset = inset
            textView.setAccessibilityIdentifier("reader.linkPreview.text")
        }
        let textWidth = width - 2 * inset.width - 10
        let measured = (text as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
        let height = ReaderNoteSheetSizing.height(
            contentHeight: ReaderNoteSheetSizing.paddedHeight(textHeight: measured),
            chromeHeight: 0, containerHeight: containerHeight)
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: height)
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        return scroll
    }
}
#endif
