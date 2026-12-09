import CoreGraphics

/// Size and action rules of the note sheet a tapped footnote/endnote reference opens.
/// The sheet is as tall as its text plus padding, never above a bit more than half the
/// screen; a longer note scrolls inside it. Flutter mirrors these numbers.
enum ReaderNoteSheetSizing {
    /// Share of the container a long note may use.
    static let maxHeightFraction: CGFloat = 0.6
    /// Comfortable space above and below the text.
    static let verticalPadding: CGFloat = 16

    /// Text height plus the padding on both sides.
    static func paddedHeight(textHeight: CGFloat) -> CGFloat {
        textHeight.rounded(.up) + 2 * verticalPadding
    }

    /// Sheet height for a padded text of `contentHeight` plus the fixed `chromeHeight`
    /// (navigation bar, bottom safe area), capped by the container.
    static func height(contentHeight: CGFloat, chromeHeight: CGFloat, containerHeight: CGFloat) -> CGFloat {
        min(chromeHeight + contentHeight, (containerHeight * maxHeightFraction).rounded(.down))
    }

    static func needsScrolling(contentHeight: CGFloat, chromeHeight: CGFloat, containerHeight: CGFloat) -> Bool {
        chromeHeight + contentHeight > (containerHeight * maxHeightFraction).rounded(.down)
    }

    /// A note opened from the chapter it lives in needs no jump; a note elsewhere (endnotes)
    /// and any same-chapter cross-reference that is not a note keep "Go to position".
    static func showsJump(originChapter: Int, targetChapter: Int, targetIsNote: Bool) -> Bool {
        originChapter != targetChapter || !targetIsNote
    }
}
