import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

@MainActor
enum EpubParagraphPresentation {
    static func applyStructuralParagraphStyles(
        to attr: NSMutableAttributedString,
        html: String,
        css: String,
        bodyFontSize: CGFloat
    ) {
        guard attr.length > 0 else { return }
        let source = html as NSString
        let blockRegex = try? NSRegularExpression(
            pattern: "(?is)<(p|h[1-6]|blockquote|li)\\b([^>]*)>"
        )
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

        for (index, match) in blockMatches.enumerated() where index < paragraphRanges.count {
            let tag = source.substring(with: match.range(at: 1)).lowercased()
            let attributes = source.substring(with: match.range(at: 2))
            let classes = classNames(in: attributes)
            let declarations = cssDeclarations(
                for: tag,
                classes: classes,
                css: css
            )
            let inline = cssDeclarations(from: inlineStyle(in: attributes))
            let merged = declarations.merging(inline) { _, inlineValue in inlineValue }
            guard merged["text-indent"] != nil || merged["margin-top"] != nil || merged["margin-bottom"] != nil else {
                continue
            }

            let range = paragraphRanges[index]
            let style = (attr.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
                ?? NSMutableParagraphStyle()
            if let value = merged["text-indent"] {
                style.firstLineHeadIndent = cssLength(value, bodyFontSize: bodyFontSize)
            }
            if let value = merged["margin-top"] {
                style.paragraphSpacingBefore = cssLength(value, bodyFontSize: bodyFontSize)
            }
            if let value = merged["margin-bottom"] {
                style.paragraphSpacing = cssLength(value, bodyFontSize: bodyFontSize)
            }
            attr.addAttribute(.paragraphStyle, value: style, range: range)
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

    private static func cssDeclarations(for tag: String, classes: [String], css: String) -> [String: String] {
        let rules = try? NSRegularExpression(pattern: "(?s)([^{}]+)\\{([^{}]*)\\}")
        let ns = css as NSString
        // Rules apply by specificity, then by order: element, then class, then element.class.
        var matched: [(specificity: Int, declarations: [String: String])] = []
        for rule in rules?.matches(in: css, range: NSRange(location: 0, length: ns.length)) ?? [] {
            let selectors = ns.substring(with: rule.range(at: 1)).lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let specificity = selectors.compactMap { selectorSpecificity($0, tag: tag, classes: classes) }.max()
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
