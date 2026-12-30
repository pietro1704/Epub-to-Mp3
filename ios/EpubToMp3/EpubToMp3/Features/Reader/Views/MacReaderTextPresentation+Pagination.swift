#if os(macOS)
import AppKit
import PDFKit

extension MacReaderTextPresentation {
    // MARK: - Page turn


    /// The page on screen, or nil when the turn must be instant. A turn that interrupts a slide ends it first.
    func pageSlideSnapshot() -> NSImage? {
        pageSlide?.removeFromSuperview()
        guard settings.readerLayout == .paginated, settings.pageTurnStyle != .none,
              !reducesMotion() else { return nil }
        return visiblePageImage()
    }

    func visiblePageImage() -> NSImage? {
        let bounds = contentScrollView.bounds
        guard !bounds.isEmpty, let bitmap = contentScrollView.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        contentScrollView.cacheDisplay(in: bounds, to: bitmap)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(bitmap)
        return image
    }

    /// The destination is already committed; two pictures slide over it, so reading state never waits for motion.
    func slidePage(from outgoing: NSImage?, forward: Bool) {
        guard let outgoing, let host = contentScrollView.superview else { return }
        contentScrollView.layoutSubtreeIfNeeded()
        guard let incoming = visiblePageImage() else { return }
        if settings.pageTurnStyle == .flip {
            curlPage(from: outgoing, to: incoming, forward: forward, in: host)
            return
        }
        let overlay = MacPageSlideView(frame: contentScrollView.frame)
        overlay.layer?.backgroundColor = settings.readerColors.background.cgColor
        let travel = forward ? overlay.bounds.width : -overlay.bounds.width
        let old = NSImageView(frame: overlay.bounds)
        old.image = outgoing
        old.setAccessibilityIdentifier("reader.pageSlide.outgoing")
        let new = NSImageView(frame: overlay.bounds.offsetBy(dx: travel, dy: 0))
        new.image = incoming
        overlay.addSubview(old)
        overlay.addSubview(new)
        host.addSubview(overlay, positioned: .above, relativeTo: contentScrollView)
        pageSlide = overlay
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = PageTurnTiming.turn
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            old.animator().setFrameOrigin(NSPoint(x: -travel, y: 0))
            new.animator().setFrameOrigin(.zero)
        }, completionHandler: { [weak overlay] in
            MainActor.assumeIsolated { overlay?.removeFromSuperview() }
        })
    }

    private func curlPage(from outgoing: NSImage, to incoming: NSImage, forward: Bool, in host: NSView) {
        guard let old = outgoing.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let new = incoming.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        curlOverlay(.init(outgoing: old, incoming: new, forward: forward), in: host).finish()
    }

    // MARK: - Trackpad swipe

    /// The sheet follows two fingers moving sideways over a paginated page; releasing past a third of the
    /// page turns it, otherwise it falls back.
    func swipePage(deltaX: CGFloat, deltaY: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase) -> Bool {
        // Momentum after a sideways release must not scroll the page that just turned.
        if !momentum.isEmpty { return swallowsMomentum }
        if phase.contains(.began) { swallowsMomentum = false }
        if isContinuousMode { return swipeChapter(deltaX: deltaX, deltaY: deltaY, phase: phase) }
        if pageSwipe == nil {
            guard phase.contains(.began) || phase.contains(.changed), abs(deltaX) > abs(deltaY) else { return false }
            guard settings.pageTurnStyle == .flip, !reducesMotion(), let starts = pageStarts() else { return false }
            pageSwipe = beginSwipe(forward: deltaX < 0, starts: starts)
            swallowsMomentum = true
        }
        guard var swipe = pageSwipe else { return false }
        swipe.travel += swipe.forward ? -deltaX : deltaX
        let progress = PageCurlSwipe.progress(travel: swipe.travel, width: contentScrollView.bounds.width)
        swipe.overlay?.show(progress)
        pageSwipe = swipe
        if phase.contains(.ended) || phase.contains(.cancelled) {
            pageSwipe = nil
            endSwipe(swipe, turns: PageCurlSwipe.turns(at: progress, cancelled: !phase.contains(.ended)))
        }
        return true
    }

    /// Whole-book scroll: a sideways swipe moves to the start of the neighbouring chapter.
    private func swipeChapter(deltaX: CGFloat, deltaY: CGFloat, phase: NSEvent.Phase) -> Bool {
        if chapterSwipeTravel == nil {
            guard phase.contains(.began) || phase.contains(.changed), abs(deltaX) > abs(deltaY) else { return false }
            chapterSwipeTravel = 0
            swallowsMomentum = true
        }
        let travel = (chapterSwipeTravel ?? 0) + deltaX
        chapterSwipeTravel = travel
        guard phase.contains(.ended) || phase.contains(.cancelled) else { return true }
        chapterSwipeTravel = nil
        let target = selectedChapter + (travel < 0 ? 1 : -1)
        guard phase.contains(.ended), abs(travel) > 60, chapter(at: target) != nil else { return true }
        persistReadingProgress()
        selectedChapter = target
        // A mounted chapter activates in place (no reload); only the scroll position moves to its start.
        showChapter(target)
        contentScrollView.contentView.scroll(to: .zero)
        contentScrollView.reflectScrolledClipView(contentScrollView.contentView)
        selectCurrentTOCRow()
        persistReadingProgress()
        return true
    }

    private func beginSwipe(forward: Bool, starts: [CGFloat]) -> MacPageSwipe {
        pageSlide?.removeFromSuperview()
        let clip = contentScrollView.contentView.bounds
        let target = forward ? starts.first { $0 > clip.minY + 0.5 } : starts.last { $0 < clip.minY - 0.5 }
        guard let target, let host = contentScrollView.superview,
              let outgoing = visiblePageImage()?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let incoming = pageImage(at: target) else {
            return MacPageSwipe(forward: forward, target: nil, overlay: nil)
        }
        let overlay = curlOverlay(.init(outgoing: outgoing, incoming: incoming, forward: forward), in: host)
        return MacPageSwipe(forward: forward, target: target, overlay: overlay)
    }

    /// The neighbouring page, drawn without moving the viewport, so reading state is untouched until release.
    private func pageImage(at offset: CGFloat) -> CGImage? {
        let clip = contentScrollView.contentView.bounds
        let rect = NSRect(x: clip.minX, y: offset, width: clip.width, height: clip.height)
        updatePageMask(at: offset)
        defer { updatePageMask() }
        guard let bitmap = textView.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        textView.cacheDisplay(in: rect, to: bitmap)
        let image = NSImage(size: rect.size, flipped: false) { [background = settings.readerColors.background] bounds in
            background.setFill()
            bounds.fill()
            return bitmap.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1,
                               respectFlipped: true, hints: nil)
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private func endSwipe(_ swipe: MacPageSwipe, turns: Bool) {
        guard turns else {
            swipe.overlay?.finish(toward: 0, duration: PageTurnTiming.release)
            return
        }
        guard let target = swipe.target, let overlay = swipe.overlay else {
            scrollPage(forward: swipe.forward)
            return
        }
        let clip = contentScrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
        contentScrollView.reflectScrolledClipView(clip)
        updatePageMask()
        overlay.finish(duration: PageTurnTiming.release)
        persistReadingProgress()
    }

    private func curlOverlay(_ frames: PageCurlFrames, in host: NSView) -> PageCurlView {
        let curl = PageCurlView(frame: contentScrollView.frame, frames: frames)
        curl.setAccessibilityElement(true)
        curl.setAccessibilityIdentifier("reader.pageCurl")
        curl.setAccessibilityLabel(L10n.string("reader.pageTurning"))
        host.addSubview(curl, positioned: .above, relativeTo: contentScrollView)
        pageSlide = curl
        return curl
    }

    // MARK: - Pagination (viewport snap) + progress restoration

    /// The line-aligned page starts of paginated one-column text, nil for every other surface.
    func pageStarts() -> [CGFloat]? {
        guard settings.readerLayout == .paginated, contentScrollView.documentView === textView,
              !MacReaderTextLayout.showsColumns(textView) else { return nil }
        return MacReaderTextLayout.pageStarts(of: textView,
                                              viewportHeight: contentScrollView.contentView.bounds.height)
    }

    func pageAligned(_ offset: CGFloat) -> CGFloat {
        guard let starts = pageStarts() else { return offset }
        return starts[MacReaderTextLayout.pageIndex(of: offset, in: starts)]
    }

    /// Covers the lines at the bottom of a page that belong to the next one. A free scroll shows everything.
    func updatePageMask(at offset: CGFloat? = nil) {
        var bounds = contentScrollView.contentView.bounds
        if let offset { bounds.origin.y = offset }
        guard let starts = pageStarts() else { pageMask.isHidden = true; return }
        let index = MacReaderTextLayout.pageIndex(of: bounds.origin.y, in: starts)
        guard abs(starts[index] - bounds.origin.y) <= 1,
              let lines = textView.cachedPageStarts?.lines,
              let range = ReaderPaginatedTextLayout.bottomOverflowMaskRange(
                  lines: lines, at: starts[index], pageHeight: bounds.height,
                  bottomInset: textView.textContainerInset.height) else { pageMask.isHidden = true; return }
        if pageMask.superview !== textView { textView.addSubview(pageMask) }
        pageMask.color = settings.readerColors.background
        pageMask.frame = NSRect(x: 0, y: range.lowerBound, width: textView.frame.width,
                                height: bounds.maxY - range.lowerBound)
        pageMask.isHidden = false
    }

    /// Column pages are exact viewport pages; one column scrolls with an overlap.
    static func pageStep(viewportHeight: CGFloat, columnar: Bool) -> CGFloat {
        max(1, viewportHeight * (columnar ? 1 : 0.9))
    }

    /// Numbers pages by the same step a page turn moves, ending where the text ends.
    func updatePageIndicator() {
        updatePageMask()
        guard !pageIndicator.isHidden, contentScrollView.documentView === textView,
              let container = textView.textContainer, let manager = textView.layoutManager else { return }
        let bounds = contentScrollView.contentView.bounds
        if let starts = pageStarts() {
            showPage(MacReaderTextLayout.pageIndex(of: bounds.origin.y, in: starts) + 1, of: starts.count)
            return
        }
        let columnar = MacReaderTextLayout.showsColumns(textView)
        let step = Self.pageStep(viewportHeight: bounds.height, columnar: columnar)
        var end = max(0, textView.frame.height - bounds.height)
        if !columnar {
            manager.ensureLayout(for: container)
            let textBottom = manager.usedRect(for: container).maxY + textView.textContainerOrigin.y
            end = min(end, max(0, textBottom - bounds.height))
        }
        let total = max(0, Int(((end - 1) / step).rounded(.up))) + 1
        let page = bounds.origin.y >= end - 1 ? total
            : min(total, max(1, Int((bounds.origin.y / step).rounded()) + 1))
        showPage(page, of: total)
    }

    func showPage(_ page: Int, of total: Int) {
        let value = L10n.string("reader.pageOf", page, total)
        if pageIndicator.stringValue != value { pageIndicator.stringValue = value }
        DeviceLog.readerPage(value)
        DeviceLog.readerPage(value)
    }

    /// In `.paginated` mode, after a trackpad/scroll-wheel gesture ends,
    /// snaps the scroll position to the nearest page start so it lands on a
    /// "page" boundary. `.scrolling` mode is untouched (free continuous
    /// scroll).
    func handleScrollDidEndLiveScroll(_ notification: Notification) {
        guard settings.readerLayout == .paginated,
              let documentView = contentScrollView.documentView else { return }
        let clipView = contentScrollView.contentView
        let maxY = max(0, documentView.frame.height - clipView.bounds.height)
        let y = clipView.bounds.origin.y
        guard let snappedY = pageStarts()?.min(by: { abs($0 - y) < abs($1 - y) })
            ?? Self.pageSnapOffset(for: y, pageHeight: clipView.bounds.height, maximumOffset: maxY) else { return }
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: snappedY))
        contentScrollView.reflectScrolledClipView(clipView)
        persistReadingProgress()
    }

    /// Page starts are multiples of the viewport height plus the final page,
    /// which starts at the maximum offset so a chapter tail shorter than a
    /// full page stays reachable. Returns the page start nearest to `offset`.
    static func pageSnapOffset(for offset: CGFloat, pageHeight: CGFloat, maximumOffset: CGFloat) -> CGFloat? {
        guard pageHeight > 0 else { return nil }
        let maximum = max(0, maximumOffset)
        let clamped = min(max(offset, 0), maximum)
        let lower = min((clamped / pageHeight).rounded(.down) * pageHeight, maximum)
        let upper = min(lower + pageHeight, maximum)
        return clamped - lower < upper - clamped ? lower : upper
    }
}
#endif
