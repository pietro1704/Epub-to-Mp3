import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

@MainActor
enum EpubParagraphPresentation {
    private static let blockPattern = "(?is)<(p|h[1-6]|blockquote|li)\\b([^>]*)>"
    private static let markerStart = "\u{E000}"
    private static let markerEnd = "\u{E001}"

    /// Tags each block that has text of its own with an invisible marker. The importer gives no paragraph to a
    /// wrapper (`<blockquote><p>`) or an empty block, and gives one to a text `<div>`, so the position of a block
    /// in the markup does not say which rendered paragraph is its own.
    static func markBlocks(in html: String) -> String {
        guard let blocks = try? NSRegularExpression(pattern: blockPattern) else { return html }
        let marked = NSMutableString(string: html)
        let matches = blocks.matches(in: html, range: NSRange(location: 0, length: (html as NSString).length))
        for (number, match) in matches.enumerated().reversed()
        where hasOwnContent(after: match, in: html as NSString) {
            marked.insert("\(markerStart)\(number)\(markerEnd)", at: NSMaxRange(match.range))
        }
        return marked as String
    }

    private static func hasOwnContent(after match: NSTextCheckingResult, in html: NSString) -> Bool {
        guard !html.substring(with: match.range).hasSuffix("/>") else { return false }
        let start = NSMaxRange(match.range)
        let next = html.substring(with: NSRange(location: start, length: min(html.length - start, 400)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return next.range(of: "(?i)^(</|<(p|h[1-6]|blockquote|li|div|ul|ol|table)\\b)",
                          options: .regularExpression) == nil
    }

    /// Reads and removes the markers: block number to the paragraph that holds it.
    private static func takeMarkers(from attr: NSMutableAttributedString) -> [Int: NSRange] {
        let pattern = "\(markerStart)([0-9]+)\(markerEnd)"
        var numbers: [(number: Int, location: Int)] = []
        while case let found = (attr.string as NSString).range(of: pattern, options: .regularExpression),
              found.location != NSNotFound {
            let digits = (attr.string as NSString).substring(with: found).dropFirst().dropLast()
            if let number = Int(digits) { numbers.append((number, found.location)) }
            attr.deleteCharacters(in: found)
        }
        let text = attr.string as NSString
        return numbers.reduce(into: [:]) { result, marker in
            guard marker.location < text.length else { return }
            result[marker.number] = text.paragraphRange(for: NSRange(location: marker.location, length: 0))
        }
    }

    static func applyStructuralParagraphStyles(
        to attr: NSMutableAttributedString,
        html: String,
        css: String,
        bodyFontSize: CGFloat
    ) {
        let markedRanges = takeMarkers(from: attr)
        guard attr.length > 0 else { return }
        let source = html as NSString
        let blockRegex = try? NSRegularExpression(pattern: blockPattern)
        let blockMatches = blockRegex?.matches(
            in: html,
            range: NSRange(location: 0, length: source.length)
        ) ?? []
        guard !blockMatches.isEmpty else { return }

        var paragraphRanges: [NSRange] = []
        var cursor = 0
        let css = styleRules(in: css)
        let rendered = attr.string as NSString
        while cursor < rendered.length {
            let range = rendered.paragraphRange(for: NSRange(location: cursor, length: 0))
            paragraphRanges.append(range)
            let next = NSMaxRange(range)
            cursor = next > cursor ? next : cursor + 1
        }

        // A wrapper has no paragraph of its own: its top margin goes to its first child.
        var wrapperTopMargin: String?
        for (index, match) in blockMatches.enumerated() {
            let tag = source.substring(with: match.range(at: 1)).lowercased()
            let attributes = source.substring(with: match.range(at: 2))
            let classes = classNames(in: attributes)
            let containers = openContainers(before: match.range.location, in: source)
            let declarations = cssDeclarations(
                for: Element(tag: tag, classes: classes),
                ancestors: containers.map(\.element),
                css: css
            )
            let inline = cssDeclarations(from: inlineStyle(in: attributes))
            var merged = declarations.merging(inline) { _, inlineValue in inlineValue }
            // Unmarked text (no importer pass) pairs blocks and paragraphs by position.
            let target = markedRanges.isEmpty
                ? (index < paragraphRanges.count ? paragraphRanges[index] : nil)
                : markedRanges[index]
            guard let range = target else {
                wrapperTopMargin = merged["margin-top"] ?? wrapperTopMargin
                continue
            }
            if merged["margin-top"] == nil { merged["margin-top"] = wrapperTopMargin }
            wrapperTopMargin = nil
            let ownLeft = boxSide(.left, of: "margin", in: merged)
            let boxes = zip(containers.map(\.element.tag), wrapperDeclarations(containers, css: css)) + [(tag, merged)]
            let inset = { (side: BoxSide) -> CGFloat in
                boxes.reduce(0) { total, box in
                    // List padding holds the markers, which the importer already indents.
                    let padding = side == .left && !["ul", "ol", "li"].contains(box.0)
                        ? boxSide(side, of: "padding", in: box.1) : nil
                    return [boxSide(side, of: "margin", in: box.1), padding].compactMap { $0 }
                        .reduce(total) { $0 + cssLength($1, bodyFontSize: bodyFontSize) }
                }
            }
            let left = inset(.left)
            let right = inset(.right)
            let movesLeftEdge = left != 0 || ownLeft != nil
            let movesRightEdge = right != 0 || boxSide(.right, of: "margin", in: merged) != nil
            guard movesLeftEdge || movesRightEdge || merged["text-indent"] != nil || merged["margin-top"] != nil
                    || merged["margin-bottom"] != nil else {
                continue
            }

            let style = (attr.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
                ?? NSMutableParagraphStyle()
            // CSS measures the first line from the left edge; the importer leaves that line at zero.
            let importedIndent = max(style.firstLineHeadIndent - style.headIndent, 0)
            let indent = merged["text-indent"].map { cssLength($0, bodyFontSize: bodyFontSize) }
            if movesLeftEdge {
                style.headIndent = left
                style.firstLineHeadIndent = left + (indent ?? importedIndent)
            } else if let indent {
                style.firstLineHeadIndent = indent
            }
            // A negative tail indent is measured from the trailing edge.
            if movesRightEdge { style.tailIndent = -right }
            if let value = merged["margin-top"] {
                style.paragraphSpacingBefore = cssLength(value, bodyFontSize: bodyFontSize)
            }
            if let value = merged["margin-bottom"] {
                style.paragraphSpacing = cssLength(value, bodyFontSize: bodyFontSize)
            }
            attr.addAttribute(.paragraphStyle, value: style, range: range)
        }
    }

    /// The raw value is the position in the `top right bottom left` shorthand.
    private enum BoxSide: Int {
        case right = 1, left = 3
        var name: String { self == .left ? "left" : "right" }
    }

    private static func boxSide(_ side: BoxSide, of property: String, in declarations: [String: String]) -> String? {
        if let value = declarations["\(property)-\(side.name)"] { return value }
        guard let sides = declarations[property]?.split(whereSeparator: \.isWhitespace), !sides.isEmpty else { return nil }
        // The omitted sides take the CSS defaults.
        return String(sides[side.rawValue < sides.count ? side.rawValue : min(sides.count - 1, 1)])
    }

    private struct Element {
        let tag: String
        let classes: [String]
    }

    private static func openContainers(before location: Int, in html: NSString) -> [(element: Element, inline: String)] {
        let containers = try? NSRegularExpression(pattern: "(?is)<(/?)(blockquote|div|section|article|aside|header|footer|nav|main|figure|table|tbody|tr|td|ul|ol|li)\\b([^>]*)>")
        var open: [(element: Element, inline: String)] = []
        for match in containers?.matches(in: html as String, range: NSRange(location: 0, length: location)) ?? [] {
            let attributes = html.substring(with: match.range(at: 3))
            if match.range(at: 1).length > 0 {
                if !open.isEmpty { open.removeLast() }
            } else if !attributes.hasSuffix("/") {
                open.append((Element(tag: html.substring(with: match.range(at: 2)).lowercased(),
                                     classes: classNames(in: attributes)), inlineStyle(in: attributes)))
            }
        }
        return open
    }

    /// The declarations of the open containers: the importer applies none of their box edges.
    private static func wrapperDeclarations(_ containers: [(element: Element, inline: String)], css: String) -> [[String: String]] {
        containers.enumerated().map { depth, container in
            cssDeclarations(for: container.element,
                            ancestors: containers.prefix(depth).map(\.element), css: css)
                .merging(cssDeclarations(from: container.inline)) { _, inline in inline }
        }
    }

    /// Leaves only rules the rule pattern can read: comments, `@charset`-like statements and print blocks would
    /// otherwise become part of the next selector or apply to the screen. Other `@media` blocks are unwrapped.
    private static func styleRules(in css: String) -> String {
        [#"(?s)/\*.*?\*/"#,
         #"(?i)@(?:charset|import|namespace)\b(?:"[^"]*"|'[^']*'|[^;{}"'])*;"#,
         #"(?i)@media\s+(?:only\s+)?print\b[^{]*\{(?:[^{}]*\{[^{}]*\})*\s*\}"#,
         #"(?i)@media\b[^{]*\{"#]
            .reduce(css) { $0.replacingOccurrences(of: $1, with: "", options: .regularExpression) }
    }

    private static func classNames(in attributes: String) -> [String] {
        guard let match = try? NSRegularExpression(pattern: "(?i)class\\s*=\\s*[\\\"']([^\\\"']+)")
            .firstMatch(in: attributes, range: NSRange(location: 0, length: (attributes as NSString).length)),
              match.numberOfRanges > 1 else { return [] }
        let ns = attributes as NSString
        return ns.substring(with: match.range(at: 1))
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
    }

    private static func inlineStyle(in attributes: String) -> String {
        guard let match = try? NSRegularExpression(pattern: "(?i)style\\s*=\\s*[\\\"']([^\\\"']+)")
            .firstMatch(in: attributes, range: NSRange(location: 0, length: (attributes as NSString).length)),
              match.numberOfRanges > 1 else { return "" }
        return (attributes as NSString).substring(with: match.range(at: 1))
    }

    private static func cssDeclarations(for element: Element, ancestors: [Element], css: String) -> [String: String] {
        let rules = try? NSRegularExpression(pattern: "(?s)([^{}]+)\\{([^{}]*)\\}")
        let ns = css as NSString
        // Rules apply by specificity, then by order: element, then class, then element.class.
        var matched: [(specificity: Int, declarations: [String: String])] = []
        for rule in rules?.matches(in: css, range: NSRange(location: 0, length: ns.length)) ?? [] {
            let selectors = ns.substring(with: rule.range(at: 1)).lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let specificity = selectors.compactMap {
                selectorSpecificity($0, tag: element.tag, classes: element.classes)
                    ?? descendantSpecificity($0, element: element, ancestors: ancestors)
            }.max()
            guard let specificity else { continue }
            matched.append((specificity, cssDeclarations(from: ns.substring(with: rule.range(at: 2)))))
        }
        return matched.enumerated()
            .sorted { ($0.element.specificity, $0.offset) < ($1.element.specificity, $1.offset) }
            .reduce(into: [:]) { result, rule in result.merge(rule.element.declarations) { _, new in new } }
    }

    private static func selectorSpecificity(_ selector: String, tag: String, classes: [String]) -> Int? {
        if selector == tag { return 1 }
        let names = classes.map { $0.lowercased() }
        if names.contains(where: { selector == "\(tag).\($0)" }) { return 11 }
        let isClass = names.contains {
            selector == ".\($0)" || selector.hasSuffix(" .\($0)") || selector.hasSuffix(">.\($0)")
        }
        return isClass ? 10 : nil
    }

    /// `blockquote p`, `.poem > p`: compounds of a tag, a class or both, joined by descendant or child
    /// combinators. Any other selector syntax does not match. The nearest matching ancestor wins, without backtracking.
    private static func descendantSpecificity(_ selector: String, element: Element, ancestors: [Element]) -> Int? {
        var parts = selector.replacingOccurrences(of: ">", with: " > ")
            .split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count > 1, let last = parts.popLast(),
              var total = selectorSpecificity(last, tag: element.tag, classes: element.classes) else { return nil }
        // The importer's markup starts inside `body`, which holds every block.
        let chain = [Element(tag: "html", classes: []), Element(tag: "body", classes: [])] + ancestors
        var limit = chain.count
        var childOnly = false
        for part in parts.reversed() {
            if part == ">" {
                childOnly = true
                continue
            }
            var found: Int?
            for index in (0..<limit).reversed() {
                if let value = selectorSpecificity(part, tag: chain[index].tag, classes: chain[index].classes) {
                    total += value
                    found = index
                    break
                }
                if childOnly { break }
            }
            guard let found else { return nil }
            limit = found
            childOnly = false
        }
        return total
    }

    private static func cssDeclarations(from text: String) -> [String: String] {
        text.split(separator: ";").reduce(into: [:]) { result, item in
            let pair = item.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            if pair.count == 2 { result[pair[0]] = pair[1] }
        }
    }

    private static func cssLength(_ raw: String, bodyFontSize: CGFloat) -> CGFloat {
        let pattern = "^\\s*([+-]?[0-9]*\\.?[0-9]+)\\s*(pt|px|pc|in|cm|mm|em|rem|%)?"
        guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: raw, range: NSRange(location: 0, length: (raw as NSString).length)),
              let number = Double((raw as NSString).substring(with: match.range(at: 1))) else { return 0 }
        let unit: String
        if match.numberOfRanges > 2 {
            let unitRange = match.range(at: 2)
            unit = unitRange.location != NSNotFound
                ? (raw as NSString).substring(with: unitRange).lowercased()
                : "pt"
        } else {
            unit = "pt"
        }
        switch unit {
        case "em", "rem": return CGFloat(number) * max(bodyFontSize, 16)
        case "%": return CGFloat(number) * max(bodyFontSize, 16) / 100
        default: return CGFloat(EpubCssLengths.points(number, unit: unit) ?? number)
        }
    }


}
