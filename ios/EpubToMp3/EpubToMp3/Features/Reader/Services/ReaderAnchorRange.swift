import Foundation

/// Maps a preview back to rendered UTF-16 coordinates, ignoring importer whitespace.
/// Ambiguous text never authorizes an arbitrary navigation destination.
enum ReaderAnchorRange {
    /// Resolve repeated words using the selected occurrence's surrounding text.
    static func sourceRange(rendered: String, selection: NSRange, in sourceText: String) -> NSRange? {
        let length = rendered.utf16.count
        guard selection.location >= 0, selection.location < length, selection.length > 0,
              selection.length <= length - selection.location, Range(selection, in: rendered) != nil else { return nil }
        let startIndex = String.Index(utf16Offset: selection.location, in: rendered)
        let endIndex = String.Index(utf16Offset: NSMaxRange(selection), in: rendered)
        guard startIndex.samePosition(in: rendered.unicodeScalars) != nil,
              endIndex.samePosition(in: rendered.unicodeScalars) != nil else { return nil }
        let renderedText = normalized(rendered)
        let source = normalized(sourceText)
        guard let first = renderedText.offsets.firstIndex(where: { $0.upperBound > selection.location }),
              let last = renderedText.offsets.lastIndex(where: { $0.lowerBound < NSMaxRange(selection) }) else { return nil }
        let selected = first..<(last + 1)
        let renderedString = renderedText.text as NSString
        let sourceString = source.text as NSString
        for padding in [32, 128, 512, renderedText.offsets.count] {
            var lower = max(0, selected.lowerBound - padding)
            var upper = min(renderedText.offsets.count, selected.upperBound + padding)
            // Context boundaries must not split a surrogate pair.
            while lower > 0 && renderedText.offsets[lower] == renderedText.offsets[lower - 1] { lower -= 1 }
            while upper < renderedText.offsets.count && renderedText.offsets[upper] == renderedText.offsets[upper - 1] { upper += 1 }
            let context = renderedString.substring(with: NSRange(location: lower, length: upper - lower))
            let match = sourceString.range(of: context)
            guard match.location != NSNotFound else { continue }
            let remaining = NSRange(location: match.location + 1, length: sourceString.length - match.location - 1)
            guard sourceString.range(of: context, range: remaining).location == NSNotFound else { continue }
            let start = match.location + selected.lowerBound - lower
            let end = match.location + selected.upperBound - lower
            return NSRange(location: source.offsets[start].lowerBound,
                length: source.offsets[end - 1].upperBound - source.offsets[start].lowerBound)
        }
        return uniqueRange(preview: (rendered as NSString).substring(with: selection), in: sourceText)
    }

    /// Best-effort position for playback only (never for navigation or editing). The longest text starting at
    /// the selection that exists in the source wins, at the occurrence closest to the same relative position;
    /// with no match at all, the relative position itself.
    static func nearestSourceRange(rendered: String, selection: NSRange, in sourceText: String) -> NSRange? {
        let length = rendered.utf16.count
        guard selection.location >= 0, selection.location < length, selection.length > 0,
              selection.length <= length - selection.location, let picked = Range(selection, in: rendered) else { return nil }
        let renderedText = normalized(rendered)
        let source = normalized(sourceText)
        guard !source.offsets.isEmpty,
              let first = renderedText.offsets.firstIndex(where: { $0.upperBound > selection.location }) else { return nil }
        let sourceString = source.text as NSString
        let estimate = Int(Double(first) / Double(renderedText.offsets.count) * Double(sourceString.length))
        let following = renderedText.text.utf16.dropFirst(first)
        let selected = normalized(String(rendered[picked])).text.utf16.count
        for size in [64, 32, 16, 8, selected] {
            guard let window = String(following.prefix(max(size, selected)))?
                .trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            let starts = occurrences(of: window, in: source.text)
            guard let start = starts.min(by: { abs($0 - estimate) < abs($1 - estimate) }) else { continue }
            let lower = source.offsets[start].lowerBound
            return NSRange(location: lower, length: source.offsets[start + window.utf16.count - 1].upperBound - lower)
        }
        var fallback = min(estimate, source.offsets.count - 1)
        while fallback > 0, source.offsets[fallback - 1] == source.offsets[fallback] { fallback -= 1 }
        return NSRange(location: source.offsets[fallback].lowerBound, length: source.offsets[fallback].count)
    }

    /// The occurrence of `preview` that the anchor points at. `marked` is the rendered chapter with
    /// `marker` before the anchored element: its position picks among repeated texts. Without a
    /// matching marked text, only unique text is accepted.
    static func anchoredRange(preview: String, marked: String?, marker: String, in rendered: String) -> NSRange? {
        if let marked, let split = marked.range(of: marker) {
            let target = normalized(preview).text.trimmingCharacters(in: .whitespacesAndNewlines)
            let before = String(marked[..<split.lowerBound])
            let whole = normalized(before + marked[split.upperBound...])
            let expected = occurrences(of: target, in: whole.text)
            let source = normalized(rendered)
            let found = occurrences(of: target, in: source.text)
            let boundary = normalized(before).text.utf16.count
            // A space collapsed across the marker may shift the boundary by one.
            if expected.count == found.count,
               let index = expected.firstIndex(where: { $0 >= boundary - 1 }) {
                let start = source.offsets[found[index]].lowerBound
                let end = source.offsets[found[index] + target.utf16.count - 1].upperBound
                return NSRange(location: start, length: end - start)
            }
        }
        return uniqueRange(preview: preview, in: rendered)
    }

    private static func occurrences(of target: String, in text: String) -> [Int] {
        guard !target.isEmpty else { return [] }
        let text = text as NSString
        var result: [Int] = []
        var location = 0
        while location < text.length {
            let match = text.range(of: target, range: NSRange(location: location, length: text.length - location))
            guard match.location != NSNotFound else { break }
            result.append(match.location)
            location = match.location + 1
        }
        return result
    }

    static func uniqueRange(preview: String, in rendered: String) -> NSRange? {
        let target = normalized(preview).text.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = normalized(rendered)
        guard !target.isEmpty else { return nil }
        let range = (source.text as NSString).range(of: target)
        guard range.location != NSNotFound else { return nil }
        let remaining = NSRange(location: range.location + 1, length: (source.text as NSString).length - range.location - 1)
        guard (source.text as NSString).range(of: target, range: remaining).location == NSNotFound,
              range.location < source.offsets.count, NSMaxRange(range) <= source.offsets.count else { return nil }
        let start = source.offsets[range.location].lowerBound
        let end = source.offsets[NSMaxRange(range) - 1].upperBound
        return NSRange(location: start, length: end - start)
    }

    private static func normalized(_ text: String) -> (text: String, offsets: [Range<Int>]) {
        var result = ""
        var offsets: [Range<Int>] = []
        var utf16 = 0
        for scalar in text.unicodeScalars {
            let length = String(scalar).utf16.count
            let range = utf16..<(utf16 + length)
            utf16 += length
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if result.last == " " {
                    if let last = offsets.indices.last { offsets[last] = offsets[last].lowerBound..<range.upperBound }
                } else { result.append(" "); offsets.append(range) }
            } else {
                result.unicodeScalars.append(scalar)
                offsets.append(contentsOf: Array(repeating: range, count: length))
            }
        }
        return (result, offsets)
    }
}
