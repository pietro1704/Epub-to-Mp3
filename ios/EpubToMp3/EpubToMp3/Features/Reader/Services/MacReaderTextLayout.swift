#if os(macOS)
import AppKit

/// Sizes an AppKit reader text view to its live scroll viewport after each
/// content or geometry change. `NSTextView(frame: .zero, ...)` otherwise
/// keeps a zero-width text container and silently draws no glyphs.
@MainActor
enum MacReaderTextLayout {
    private static let columnGap: CGFloat = 48
    /// A narrow window shows fewer columns instead of unreadable ones.
    private static let minimumColumnWidth: CGFloat = 220

    static func fit(_ textView: NSTextView, in scrollView: NSScrollView, columns: Int = 1, paginated: Bool = false) {
        let viewport = scrollView.contentView.bounds
        guard viewport.width > 0, viewport.height > 0,
              let container = textView.textContainer,
              let layoutManager = textView.layoutManager else { return }
        (textView as? MacReaderTextView)?.cachedPageStarts = nil
        textView.minSize = .zero

        let usableWidth = viewport.width - textView.textContainerInset.width * 2
        let fitting = Int((usableWidth + columnGap) / (minimumColumnWidth + columnGap))
        let count = max(1, min(columns, fitting))
        if let host = textView as? MacReaderTextView {
            removeColumns(host, layoutManager: layoutManager)
            if count > 1 {
                fitColumns(count, in: host, container: container, layoutManager: layoutManager, viewport: viewport.size)
                return
            }
        }

        // Width tracking can invalidate layout when the view frame changes.
        // Commit the final width before measuring any glyphs.
        textView.setFrameSize(NSSize(width: viewport.width, height: textView.frame.height))
        container.widthTracksTextView = true
        container.containerSize = NSSize(
            width: max(1, viewport.width - textView.textContainerInset.width * 2),
            height: .greatestFiniteMagnitude
        )
        fitInlineImages(textView, container: container, viewportHeight: viewport.height)
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: textView.textStorage?.length ?? 0))
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container)
        // NSTextView's used rect can include fractional paragraph spacing
        // beyond the last visible glyph. Base the scroll extent on its actual
        // document-space bottom so chapter-end navigation and clipping checks
        // agree on the same final geometry.
        let height = max(viewport.height, ceil(used.maxY + textView.textContainerInset.height))
        textView.setFrameOrigin(.zero)
        textView.setFrameSize(NSSize(width: viewport.width, height: height))
        guard paginated, let last = pageStarts(of: textView, viewportHeight: viewport.height).last else { return }
        // The last page must be able to scroll to its own first line. The minimum size keeps AppKit's own
        // size-to-fit from shrinking the view back to the text, which would drag that page backwards.
        let pagedHeight = max(height, last + viewport.height)
        textView.minSize = NSSize(width: 0, height: pagedHeight)
        textView.setFrameSize(NSSize(width: viewport.width, height: pagedHeight))
        // Measuring above shrank the view, which pulls a viewport on the last page backwards. Put it back.
        let restored = min(viewport.origin.y, pagedHeight - viewport.height)
        if restored > scrollView.contentView.bounds.origin.y + 0.5 {
            scrollView.contentView.scroll(to: NSPoint(x: viewport.origin.x, y: restored))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    /// One-column pages: each one starts at the top of the first line that did not fit on the previous page, so a
    /// line is never split between two pages nor shown twice. A line taller than a page is split by height.
    static func pageStarts(of textView: NSTextView, viewportHeight: CGFloat) -> [CGFloat] {
        guard viewportHeight > 0, let manager = textView.layoutManager,
              let container = textView.textContainer else { return [0] }
        let host = textView as? MacReaderTextView
        if let cached = host?.cachedPageStarts, cached.viewportHeight == viewportHeight { return cached.starts }
        manager.ensureLayout(for: container)
        let originY = textView.textContainerOrigin.y
        let usable = max(1, viewportHeight - textView.textContainerInset.height)
        var starts: [CGFloat] = [0]
        let inkEnd = ReaderPaginatedTextLayout.inkEnd(of: manager)
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { rect, _, _, glyphs, _ in
            // Trailing blank lines draw nothing, so they never earn a page.
            guard manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).location < inkEnd else { return }
            var line = rect.union(manager.boundingRect(forGlyphRange: glyphs, in: container))
                .offsetBy(dx: 0, dy: originY)
            // A picture is fitted to the page height, so the spacing under it must not push it off the page.
            if let bottom = pictureBottom(inLine: glyphs, of: manager) {
                line.size.height = max(0, rect.minY + bottom + originY - line.minY)
            }
            while line.maxY > starts[starts.count - 1] + usable + 0.5 {
                let current = starts[starts.count - 1]
                starts.append(line.minY > current + 0.5 ? line.minY : current + usable)
            }
        }
        host?.cachedPageStarts = (viewportHeight, starts)
        return starts
    }

    /// For a line that draws nothing but a picture, the picture's bottom edge below the line's top.
    private static func pictureBottom(inLine glyphs: NSRange, of manager: NSLayoutManager) -> CGFloat? {
        guard let text = manager.textStorage?.string as NSString? else { return nil }
        let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let drawn = text.substring(with: characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard drawn == "\u{FFFC}" else { return nil }
        let picture = text.range(of: "\u{FFFC}", range: characters)
        // An attachment sits on the baseline.
        return manager.location(forGlyphAt: manager.glyphIndexForCharacter(at: picture.location)).y
    }

    /// The page that holds the document position `y`.
    static func pageIndex(of y: CGFloat, in starts: [CGFloat]) -> Int {
        starts.lastIndex { $0 <= y + 1 } ?? 0
    }

    static func showsColumns(_ textView: NSTextView) -> Bool {
        (textView.layoutManager?.textContainers.count ?? 0) > 1
    }

    /// The line holding `index`, in `textView` coordinates, whichever column draws it.
    static func lineRect(forCharacterAt index: Int, in textView: NSTextView) -> NSRect? {
        guard let manager = textView.layoutManager, index >= 0, index < textView.textStorage?.length ?? 0 else { return nil }
        let glyph = manager.glyphIndexForCharacter(at: index)
        guard let container = manager.textContainer(forGlyphAt: glyph, effectiveRange: nil),
              let host = container.textView else { return nil }
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            .offsetBy(dx: host.textContainerOrigin.x, dy: host.textContainerOrigin.y)
        return textView.convert(line, from: host)
    }

    /// The characters drawn inside `rect` (`textView` coordinates), across all columns.
    static func characterRange(in rect: NSRect, of textView: NSTextView) -> NSRange? {
        guard let manager = textView.layoutManager else { return nil }
        var result: NSRange?
        for container in manager.textContainers {
            guard let host = container.textView else { continue }
            let origin = host.textContainerOrigin
            let local = textView.convert(rect, to: host).offsetBy(dx: -origin.x, dy: -origin.y)
            let area = local.intersection(NSRect(origin: .zero, size: container.containerSize))
            guard !area.isEmpty else { continue }
            let glyphs = manager.glyphRange(forBoundingRect: area, in: container)
            guard glyphs.length > 0 else { continue }
            let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            result = result.map { NSUnionRange($0, characters) } ?? characters
        }
        return result
    }

    private static func removeColumns(_ textView: MacReaderTextView, layoutManager: NSLayoutManager) {
        guard !textView.columnViews.isEmpty else { return }
        while layoutManager.textContainers.count > 1 {
            layoutManager.removeTextContainer(at: layoutManager.textContainers.count - 1)
        }
        textView.columnViews.forEach { $0.removeFromSuperview() }
        textView.columnViews = []
        textView.isVerticallyResizable = true
        textView.delegate = textView
    }

    /// Flows the chapter through linked containers: every page is one viewport
    /// tall and holds `count` columns, so page snapping stays on page starts.
    private static func fitColumns(_ count: Int, in textView: MacReaderTextView, container: NSTextContainer,
                                   layoutManager: NSLayoutManager, viewport: NSSize) {
        let inset = textView.textContainerInset
        let width = floor((viewport.width - inset.width * 2 - columnGap * CGFloat(count - 1)) / CGFloat(count))
        let size = NSSize(width: max(1, width), height: max(1, viewport.height - inset.height * 2))
        textView.isVerticallyResizable = false
        container.widthTracksTextView = false
        container.containerSize = size
        textView.setFrameOrigin(.zero)
        textView.setFrameSize(viewport)
        fitInlineImages(textView, container: container, viewportHeight: viewport.height)

        var last = container
        var pages = 1
        while true {
            layoutManager.ensureLayout(for: last)
            let glyphs = layoutManager.glyphRange(for: last)
            // An empty column means the next glyph can never fit; stop there.
            guard glyphs.length > 0, NSMaxRange(glyphs) < layoutManager.numberOfGlyphs else { break }
            let index = layoutManager.textContainers.count
            let next = NSTextContainer(size: size)
            next.widthTracksTextView = false
            layoutManager.addTextContainer(next)
            pages = index / count + 1
            let frame = NSRect(x: inset.width + CGFloat(index % count) * (size.width + columnGap),
                               y: CGFloat(index / count) * viewport.height + inset.height,
                               width: size.width, height: size.height)
            let column = textView.makeColumn(frame: frame, container: next)
            textView.addSubview(column)
            textView.columnViews.append(column)
            last = next
        }
        // Linked text views share one delegate; creating a column replaced it.
        textView.delegate = textView
        textView.setFrameSize(NSSize(width: viewport.width, height: CGFloat(pages) * viewport.height))
    }

    /// MAC-READER-IMAGE-FIT: inline EPUB figures keep their intrinsic size
    /// unless sized to the visible page, like the iOS reader does.
    private static func fitInlineImages(_ textView: NSTextView, container: NSTextContainer, viewportHeight: CGFloat) {
        guard let storage = textView.textStorage else { return }
        let width = container.containerSize.width - container.lineFragmentPadding * 2
        let height = viewportHeight - textView.textContainerInset.height * 2
        // The shared helper resizes the stored attachments in place; only the
        // glyph layout needs to learn about it.
        guard ReaderInlineImageLayout.fitting(storage, maximumWidth: width, maximumHeight: height) != nil else { return }
        storage.beginEditing()
        storage.edited(.editedAttributes, range: NSRange(location: 0, length: storage.length), changeInLength: 0)
        storage.endEditing()
    }
}
#endif
