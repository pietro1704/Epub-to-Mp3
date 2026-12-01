import Foundation

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Sizes inline EPUB image attachments to the reader's usable text width.
///
/// Returning `nil` means every attachment already has the required bounds,
/// allowing the caller to avoid replacing an entire attributed chapter during
/// a harmless layout pass.
enum ReaderInlineImageLayout {
    static func fitting(
        _ source: NSAttributedString,
        maximumWidth: CGFloat,
        maximumHeight: CGFloat? = nil
    ) -> NSAttributedString? {
        guard source.length > 0, maximumWidth > 0 else { return nil }

        let fitted = NSMutableAttributedString(attributedString: source)
        var changed = false
        fitted.enumerateAttribute(
            .attachment,
            in: NSRange(location: 0, length: fitted.length)
        ) { value, range, _ in
            guard let attachment = value as? NSTextAttachment,
                  let image = attachment.image else {
                return
            }
            let imageSize = image.size
            guard imageSize.width > 0, imageSize.height > 0 else { return }

            // Taller than a page, an image cannot be paginated: cap it to the usable page height as well.
            var heightLimit: CGFloat?
            if let maximumHeight, maximumHeight > 0 {
                let spacing = limitVerticalSpacing(in: fitted, at: range, to: maximumHeight * maximumMarginShare)
                changed = changed || spacing.changed
                heightLimit = min(maximumHeight, maximumHeight / pageShare - spacing.total - lineAllowance)
            }
            let heightScale = heightLimit.map { max(1, $0) / imageSize.height } ?? 1
            let scale = min(1, maximumWidth / imageSize.width, heightScale)
            let size = CGSize(
                width: imageSize.width * scale,
                height: imageSize.height * scale
            )
            guard attachment.bounds.size != size else { return }
            attachment.bounds = CGRect(origin: .zero, size: size)
            changed = true
        }

        return changed ? fitted : nil
    }

    /// `maximumHeight` is this share of the usable page; the rest is slack for the picture's line.
    private static let pageShare: CGFloat = 0.9
    private static let maximumMarginShare: CGFloat = 0.2
    /// Room below the baseline of the picture's line.
    private static let lineAllowance: CGFloat = 24

    /// TextKit counts paragraph spacing as part of the picture's line, which cannot be split across pages: publisher
    /// margins are bounded, and what remains is returned so the picture can leave room for it.
    private static func limitVerticalSpacing(
        in text: NSMutableAttributedString,
        at range: NSRange,
        to limit: CGFloat
    ) -> (total: CGFloat, changed: Bool) {
        guard let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
        else { return (0, false) }
        let before = min(style.paragraphSpacingBefore, limit)
        let after = min(style.paragraphSpacing, limit)
        let total = before + after + style.lineSpacing
        guard before != style.paragraphSpacingBefore || after != style.paragraphSpacing,
              let bounded = style.mutableCopy() as? NSMutableParagraphStyle else { return (total, false) }
        bounded.paragraphSpacingBefore = before
        bounded.paragraphSpacing = after
        let paragraph = (text.string as NSString).paragraphRange(for: range)
        text.addAttribute(.paragraphStyle, value: bounded, range: paragraph)
        return (total, true)
    }
}
