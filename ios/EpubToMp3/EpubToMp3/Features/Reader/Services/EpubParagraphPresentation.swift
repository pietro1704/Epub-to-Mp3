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

        let elements = elements(in: source)
        // A wrapper has no paragraph of its own: its top margin goes to its first child.
        var wrapperTopMargin: String?
        for (index, match) in blockMatches.enumerated() {
            let tag = source.substring(with: match.range(at: 1)).lowercased()
            let attributes = source.substring(with: match.range(at: 2))
            let classes = classNames(in: attributes)
            let element = elements[match.range.location] ?? Element(tag: tag, classes: classes, inline: "")
            let containers = Array(sequence(first: element, next: \.parent).dropFirst()
                .prefix { !["body", "html"].contains($0.tag) }.reversed())
            let declarations = cssDeclarations(for: element, css: css)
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
            let boxes = zip(containers.map(\.tag), wrapperDeclarations(containers, css: css)) + [(tag, merged)]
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

    private final class Element {
        let tag: String
        let id: String
        let classes: [String]
        let inline: String
        let parent: Element?
        let previous: Element?

        init(tag: String, id: String = "", classes: [String], inline: String,
             parent: Element? = nil, previous: Element? = nil) {
            (self.tag, self.id, self.classes, self.inline) = (tag, id, classes, inline)
            (self.parent, self.previous) = (parent, previous)
        }
    }

    /// Every element of the markup by the location of its opening tag, linked to its parent and previous sibling.
    private static func elements(in html: NSString) -> [Int: Element] {
        let tags = try? NSRegularExpression(pattern: "(?s)<!--.*?-->|<(/?)([A-Za-z][A-Za-z0-9:_-]*)((?:\"[^\"]*\"|'[^']*'|[^'\">])*)>")
        let root = Element(tag: "html", classes: [], inline: "")
        // The importer's markup starts inside `body`, which holds every block.
        var open = [Element(tag: "body", classes: [], inline: "", parent: root)]
        var lastChild: [ObjectIdentifier: Element] = [:]
        var result: [Int: Element] = [:]
        for match in tags?.matches(in: html as String, range: NSRange(location: 0, length: html.length)) ?? [] {
            guard match.range(at: 2).location != NSNotFound else { continue }
            let tag = html.substring(with: match.range(at: 2)).lowercased()
            let attributes = html.substring(with: match.range(at: 3))
            if match.range(at: 1).length > 0 {
                if let index = open.lastIndex(where: { $0.tag == tag }), index > 0 { open.removeSubrange(index...) }
                continue
            }
            // HTML closes an open paragraph when the next one starts.
            if tag == "p", open.count > 1, open[open.count - 1].tag == "p" { open.removeLast() }
            let parent = open[open.count - 1]
            let element = Element(tag: tag, id: identifier(in: attributes), classes: classNames(in: attributes),
                                  inline: inlineStyle(in: attributes),
                                  parent: parent, previous: lastChild[ObjectIdentifier(parent)])
            lastChild[ObjectIdentifier(parent)] = element
            result[match.range.location] = element
            if !attributes.hasSuffix("/"), !["br", "hr", "img", "input", "meta", "link", "wbr"].contains(tag) {
                open.append(element)
            }
        }
        return result
    }

    /// The declarations of the open containers: the importer applies none of their box edges.
    private static func wrapperDeclarations(_ containers: [Element], css: String) -> [[String: String]] {
        containers.map { container in
            cssDeclarations(for: container, css: css)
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

    private static func identifier(in attributes: String) -> String {
        guard let found = attributes.range(of: "(?i)(?<![-:\\w])id\\s*=\\s*[\"'][^\"']+", options: .regularExpression),
              let quote = attributes[found].firstIndex(where: { $0 == "\"" || $0 == "'" }) else { return "" }
        return attributes[attributes.index(after: quote)..<found.upperBound].lowercased()
    }

    private static func inlineStyle(in attributes: String) -> String {
        guard let match = try? NSRegularExpression(pattern: "(?i)style\\s*=\\s*[\\\"']([^\\\"']+)")
            .firstMatch(in: attributes, range: NSRange(location: 0, length: (attributes as NSString).length)),
              match.numberOfRanges > 1 else { return "" }
        return (attributes as NSString).substring(with: match.range(at: 1))
    }

    private static func cssDeclarations(for element: Element, css: String) -> [String: String] {
        let rules = try? NSRegularExpression(pattern: "(?s)([^{}]+)\\{([^{}]*)\\}")
        let ns = css as NSString
        // Rules apply by specificity, then by order: element, then class, then element.class.
        var matched: [(specificity: Int, declarations: [String: String])] = []
        for rule in rules?.matches(in: css, range: NSRange(location: 0, length: ns.length)) ?? [] {
            let selectors = ns.substring(with: rule.range(at: 1)).lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let specificity = selectors.compactMap { selector -> Int? in
                // A final class matches by itself unless siblings decide: `body.x .y` names classes unseen here.
                let loose = selector.contains("+") || selector.contains("~")
                    ? nil : selectorSpecificity(selector, tag: element.tag, classes: element.classes)
                return [loose, combinedSpecificity(compounds(of: selector)[...], element: element)].compactMap { $0 }.max()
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

    /// The compounds and combinators of a selector, with a space standing for the descendant combinator.
    private static func compounds(of selector: String) -> [String] {
        var parts: [String] = []
        for word in selector.replacingOccurrences(of: "([>+~])", with: " $1 ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).map(String.init) {
            let isCombinator = [">", "+", "~"].contains(word)
            if !isCombinator, let last = parts.last, ![">", "+", "~", " "].contains(last) { parts.append(" ") }
            parts.append(word)
        }
        return parts
    }

    /// `blockquote p`, `.poem > p`, `h2 + p`, `p:first-child`, `#dedication p`: matched from the last compound backwards, trying
    /// every ancestor or sibling a combinator allows. Any other selector syntax does not match.
    private static func combinedSpecificity(_ parts: ArraySlice<String>, element: Element) -> Int? {
        guard let last = parts.last, let own = compoundSpecificity(last, element: element) else { return nil }
        let rest = parts.dropLast()
        guard let combinator = rest.last else { return own }
        let candidates: [Element]
        switch combinator {
        case ">": candidates = element.parent.map { [$0] } ?? []
        case "+": candidates = element.previous.map { [$0] } ?? []
        case "~": candidates = element.previous.map { Array(sequence(first: $0, next: \.previous)) } ?? []
        default: candidates = Array(sequence(first: element, next: \.parent).dropFirst())
        }
        for candidate in candidates {
            if let other = combinedSpecificity(rest.dropLast(), element: candidate) { return own + other }
        }
        return nil
    }

    private static func compoundSpecificity(_ compound: String, element: Element) -> Int? {
        var pieces = compound.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        var name = pieces.removeFirst()
        var total = 0
        if let id = name.range(of: "#[-\\w]+", options: .regularExpression) {
            guard name[id].dropFirst() == element.id[...] else { return nil }
            name.removeSubrange(id)
            total = 100
        }
        for pseudo in pieces {
            switch pseudo {
            case "first-child" where element.previous == nil: total += 10
            case "first-of-type" where element.previous.map({ first in
                !sequence(first: first, next: \.previous).contains { $0.tag == element.tag }
            }) ?? true: total += 10
            default: return nil
            }
        }
        if name.isEmpty { return total > 0 ? total : nil }
        return selectorSpecificity(name, tag: element.tag, classes: element.classes).map { total + $0 }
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
