import Foundation

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Measures the complete height of a paginated text container.
///
/// A reader page is only a viewport over the text view. Measuring with the
/// viewport-sized text container makes TextKit stop laying out after page one,
/// which in turn clips the remaining chapter when that height becomes an Auto
/// Layout constraint.
@MainActor
enum ReaderPaginatedTextLayout {
    /// The complete, glyph-safe pagination decision for one final viewport.
    /// Presentation code may apply this result, but must not recreate page
    /// boundaries by re-enumerating TextKit line fragments.
    struct Input {
        let layoutManager: NSLayoutManager
        let textContainer: NSTextContainer
        let topInset: CGFloat
        let bottomInset: CGFloat
        let pageHeight: CGFloat

        init(
            layoutManager: NSLayoutManager,
            textContainer: NSTextContainer,
            topInset: CGFloat,
            bottomInset: CGFloat,
            pageHeight: CGFloat
        ) {
            self.layoutManager = layoutManager
            self.textContainer = textContainer
            self.topInset = max(0, topInset)
            self.bottomInset = max(0, bottomInset)
            self.pageHeight = max(0, pageHeight)
        }

        var verticalInset: CGFloat { topInset + bottomInset }
    }

    /// One TextKit line made safe for every glyph it renders. `contentRect`
    /// is expressed in scroll-content coordinates, after the UITextView top
    /// inset has been applied; `containerRect` remains in TextKit's native
    /// container coordinates for callers that need its glyph range.
    struct ProtectedFragment: Equatable {
        let glyphRange: NSRange
        let containerRect: CGRect
        let contentRect: CGRect
    }

    struct ClippingReport {
        let intersectingFragments: [ProtectedFragment]
        let clippedFragments: [ProtectedFragment]

        var clippedLineCount: Int { clippedFragments.count }
    }

    struct Result {
        let contentHeight: CGFloat
        let canonicalPageOffsets: [CGFloat]
        let protectedFragments: [ProtectedFragment]
        /// A fragment taller than the usable page cannot satisfy normal
        /// pagination. The caller must use its explicit non-clipping fallback
        /// instead of pretending a canonical page boundary is valid.
        let oversizedFragment: ProtectedFragment?
        let pageHeight: CGFloat
        let bottomInset: CGFloat

        /// The caller must present this chapter continuously because a whole
        /// protected fragment cannot fit in the physical paginated viewport.
        var requiresScrollingFallback: Bool { oversizedFragment != nil }

        func pageIndex(at contentOffset: CGFloat) -> Int {
            ReaderPaginatedTextLayout.pageIndex(of: contentOffset, in: canonicalPageOffsets)
        }

        func pageOffset(for pageIndex: Int) -> CGFloat {
            canonicalPageOffsets[min(max(0, pageIndex), canonicalPageOffsets.count - 1)]
        }

        func clippingReport(at contentOffset: CGFloat) -> ClippingReport {
            let viewport = readingViewport(at: contentOffset)
            let epsilon: CGFloat = 0.5
            let intersecting = protectedFragments.filter {
                $0.contentRect.maxY > viewport.minY + epsilon
                    && $0.contentRect.minY < viewport.maxY - epsilon
            }
            return ClippingReport(
                intersectingFragments: intersecting,
                clippedFragments: intersecting.filter {
                    $0.contentRect.minY < viewport.minY - epsilon
                        || $0.contentRect.maxY > viewport.maxY + epsilon
                }
            )
        }

        /// The bottom slice of the viewport which must be covered as a
        /// defense-in-depth presentation measure when part of the following
        /// protected fragment is on screen. That fragment may cross the
        /// reading limit or start below it, inside the bottom inset: either
        /// way it belongs to the next page. This is never a substitute for a
        /// clean `clippingReport` on a canonical page.
        func bottomOverflowMaskRange(at contentOffset: CGFloat) -> ClosedRange<CGFloat>? {
            ReaderPaginatedTextLayout.bottomOverflowMaskRange(
                lines: protectedFragments.map(\.contentRect), at: contentOffset,
                pageHeight: pageHeight, bottomInset: bottomInset)
        }

        /// A raw chrome-transition offset can begin in the middle of a line.
        /// Preserve that exact offset, but conceal the incomplete leading
        /// slice until the first whole line rather than ever rendering a
        /// chopped glyph at the top edge.
        func topOverflowMaskRange(at contentOffset: CGFloat) -> ClosedRange<CGFloat>? {
            let viewport = readingViewport(at: contentOffset)
            let report = clippingReport(at: contentOffset)
            guard report.clippedFragments.contains(where: { $0.contentRect.minY < viewport.minY - 0.5 }) else {
                return nil
            }
            guard let firstCompleteTop = report.intersectingFragments
                .filter({ $0.contentRect.minY >= viewport.minY - 0.5 && $0.contentRect.maxY <= viewport.maxY + 0.5 })
                .map(\.contentRect.minY)
                .min(), firstCompleteTop > viewport.minY + 0.5 else {
                return nil
            }
            return viewport.minY...firstCompleteTop
        }

        private func readingViewport(at contentOffset: CGFloat) -> CGRect {
            CGRect(
                x: 0,
                y: contentOffset,
                width: 1,
                height: max(0, pageHeight - bottomInset)
            )
        }

    }

    /// Calculates all pagination facts from one TextKit pass. The caller must
    /// invoke this only after the viewport has final, committed geometry.
    static func layout(_ input: Input) -> Result {
        let textContainer = input.textContainer
        let currentSize = textContainer.size
        textContainer.size = CGSize(
            width: max(currentSize.width, 1),
            height: .greatestFiniteMagnitude
        )
        input.layoutManager.ensureLayout(for: textContainer)
        let glyphRange = input.layoutManager.glyphRange(for: textContainer)
        guard glyphRange.length > 0 else {
            return Result(
                contentHeight: max(input.pageHeight, 1),
                canonicalPageOffsets: [0],
                protectedFragments: [],
                oversizedFragment: nil,
                pageHeight: input.pageHeight,
                bottomInset: input.bottomInset
            )
        }

        let fragments = lineFragments(of: input.layoutManager, in: textContainer).map {
            ProtectedFragment(glyphRange: $0.glyphRange, containerRect: $0.rect,
                              contentRect: $0.rect.offsetBy(dx: 0, dy: input.topInset))
        }
        guard let lastFragment = fragments.last else {
            return Result(
                contentHeight: max(input.pageHeight, 1),
                canonicalPageOffsets: [0],
                protectedFragments: [],
                oversizedFragment: nil,
                pageHeight: input.pageHeight,
                bottomInset: input.bottomInset
            )
        }

        let usableHeight = max(0, input.pageHeight - input.verticalInset)
        let naturalHeight = ceil(lastFragment.containerRect.maxY + input.verticalInset)
        let contentHeight = max(input.pageHeight, naturalHeight)
        let oversized = fragments.first(where: { $0.containerRect.height > usableHeight + 0.5 })

        guard input.pageHeight > input.verticalInset, !fragments.isEmpty else {
            return Result(
                contentHeight: contentHeight,
                canonicalPageOffsets: [0],
                protectedFragments: fragments,
                oversizedFragment: oversized,
                pageHeight: input.pageHeight,
                bottomInset: input.bottomInset
            )
        }

        var offsets = pageStarts(lines: fragments.map(\.contentRect),
                                 usableHeight: input.pageHeight - input.bottomInset)
        // Fill the final page without starting inside a protected fragment.
        // The nearest line boundary after the natural scroll extent keeps
        // trailing space small; reserve enough height to make it reachable.
        let naturalFinalOffset = max(0, contentHeight - input.pageHeight)
        if let lastOffset = offsets.last,
           let finalFragment = fragments.first(where: {
               $0.contentRect.minY >= naturalFinalOffset
                   && $0.contentRect.minY <= lastOffset
           }) {
            offsets[offsets.count - 1] = finalFragment.contentRect.minY
        }
        return Result(
            contentHeight: max(contentHeight, (offsets.last ?? 0) + input.pageHeight),
            canonicalPageOffsets: offsets,
            protectedFragments: fragments,
            oversizedFragment: oversized,
            pageHeight: input.pageHeight,
            bottomInset: input.bottomInset
        )
    }

    /// The measured lines of `container` that pages are cut between, in container coordinates.
    /// Both the UIKit and the AppKit reader paginate over these. The lines of one table row are one
    /// entry: the cells sit side by side and the shorter ones are centred on the row.
    static func lineFragments(of manager: NSLayoutManager, in container: NSTextContainer)
        -> [(glyphRange: NSRange, rect: CGRect)] {
        var lines: [(glyphRange: NSRange, lineRect: CGRect, rect: CGRect)] = []
        // Trailing blank lines draw nothing, so they never earn a page.
        let inkEnd = inkEnd(of: manager)
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { lineRect, _, _, glyphs, _ in
            guard manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).location < inkEnd else { return }
            var rect = lineRect.union(manager.boundingRect(forGlyphRange: glyphs, in: container))
            // A picture is fitted to the page height, so the spacing under it must not push it off the page.
            if let bottom = pictureBottom(inLine: glyphs, of: manager) {
                rect.size.height = max(0, lineRect.minY + bottom - rect.minY)
            }
            guard rect.height > 0 else { return }
            lines.append((glyphs, lineRect, rect))
        }
        return joiningSideBySideLines(lines)
    }

    /// Lines of a paragraph tile the page, but table cells sit side by side and a cell can straddle the
    /// lines of the next one. A page cut between such lines would split a row in half, so lines whose
    /// line boxes overlap become one fragment, in top-to-bottom order.
    nonisolated static func joiningSideBySideLines(
        _ lines: [(glyphRange: NSRange, lineRect: CGRect, rect: CGRect)]
    ) -> [(glyphRange: NSRange, rect: CGRect)] {
        var joined: [(glyphRange: NSRange, rect: CGRect)] = []
        var bandBottom = -CGFloat.greatestFiniteMagnitude
        for line in lines.sorted(by: { ($0.lineRect.minY, $0.lineRect.minX) < ($1.lineRect.minY, $1.lineRect.minX) }) {
            if var last = joined.last, line.lineRect.minY < bandBottom - 1 {
                last.glyphRange = NSUnionRange(last.glyphRange, line.glyphRange)
                last.rect = last.rect.union(line.rect)
                joined[joined.count - 1] = last
                bandBottom = max(bandBottom, line.lineRect.maxY)
            } else {
                joined.append((line.glyphRange, line.rect))
                bandBottom = line.lineRect.maxY
            }
        }
        return joined
    }

    /// The page that holds `offset`; `tolerance` absorbs a scroll position that lands just short of a page start.
    nonisolated static func pageIndex(of offset: CGFloat, in starts: [CGFloat], tolerance: CGFloat = 0.5) -> Int {
        starts.lastIndex { $0 <= offset + tolerance } ?? 0
    }

    /// The slice at the bottom of a page to cover: from the last whole line to the viewport edge, when part of
    /// the following line is on screen. `lines` are in scroll-content coordinates.
    nonisolated static func bottomOverflowMaskRange(lines: [CGRect], at offset: CGFloat, pageHeight: CGFloat,
                                        bottomInset: CGFloat) -> ClosedRange<CGFloat>? {
        let limit = offset + max(0, pageHeight - bottomInset)
        guard let following = lines.first(where: { $0.maxY > limit + 0.5 }),
              following.minY < offset + pageHeight - 0.5,
              let lastBottom = lines.filter({ $0.minY >= offset - 0.5 && $0.maxY <= limit + 0.5 })
                  .map(\.maxY).max() else { return nil }
        return min(lastBottom, limit)...limit
    }

    /// Where each page begins: at the top of the first line that did not fit on the previous one, so a line is
    /// never split between two pages. A line taller than the usable height continues where it stopped showing.
    static func pageStarts(lines: [CGRect], usableHeight: CGFloat) -> [CGFloat] {
        let usable = max(1, usableHeight)
        var starts: [CGFloat] = [0]
        for line in lines {
            while line.maxY > starts[starts.count - 1] + usable + 0.5 {
                let current = starts[starts.count - 1]
                starts.append(line.minY > current + 0.5 ? line.minY : current + usable)
            }
        }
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

    /// The UTF-16 offset just past the last character that draws something (pictures count).
    static func inkEnd(of layoutManager: NSLayoutManager) -> Int {
        let text = (layoutManager.textStorage?.string ?? "") as NSString
        let last = text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, options: .backwards)
        return last.location == NSNotFound ? 0 : NSMaxRange(last)
    }

    static func measuredContentHeight(
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        verticalInset: CGFloat,
        topInset: CGFloat = 0,
        pageHeight: CGFloat
    ) -> CGFloat {
        layout(Input(
            layoutManager: layoutManager,
            textContainer: textContainer,
            topInset: topInset,
            bottomInset: max(0, verticalInset - topInset),
            pageHeight: pageHeight
        )).contentHeight
    }

    /// Scroll offsets that begin each viewport on a full TextKit line
    /// fragment. Fixed-height offsets split a line between two reader pages;
    /// these offsets preserve the entire line at the start of the next page.
    static func pageOffsets(
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        verticalInset: CGFloat,
        topInset: CGFloat = 0,
        pageHeight: CGFloat
    ) -> [CGFloat] {
        layout(Input(
            layoutManager: layoutManager,
            textContainer: textContainer,
            topInset: topInset,
            bottomInset: max(0, verticalInset - topInset),
            pageHeight: pageHeight
        )).canonicalPageOffsets
    }
}
