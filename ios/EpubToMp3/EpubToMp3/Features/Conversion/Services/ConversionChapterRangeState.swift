import Foundation

/// A chapter offered by the Rust range contract, in source order.
struct ConversionChapterOption: Decodable, Equatable {
    let position: Int
    let number: String
    let title: String
    let level: Int
    let label: String

    init(position: Int, number: String, title: String, level: Int) {
        self.position = position
        self.number = number
        self.title = title
        self.level = level
        label = title.isEmpty ? number : "\(number) \(title)"
    }

    var menuTitle: String { label }
    var indentation: Int { min(level, 4) }
    var displayTitle: String { String(repeating: "\u{2003}", count: indentation) + label }
}

struct ConversionChapterRangeState {
    enum Mode: Equatable { case all, range }

    private(set) var options: [ConversionChapterOption] = []
    private(set) var mode: Mode = .all
    private(set) var from = 0
    private(set) var to = 0
    private(set) var text = ""

    var isAvailable: Bool { !options.isEmpty }
    var toOptions: [ConversionChapterOption] { options.filter { $0.position >= from } }

    mutating func setOptions(_ options: [ConversionChapterOption], matching text: String) {
        self.options = options
        from = 0
        to = max(options.count - 1, 0)
        selectAll()
        apply(text: text)
    }

    mutating func selectAll() {
        mode = .all
        text = ""
    }

    mutating func selectRange() { select(from: from, to: to) }

    mutating func select(from position: Int) { select(from: position, to: max(to, position)) }
    mutating func select(to position: Int) { select(from: from, to: position) }

    private mutating func select(from: Int, to: Int) {
        guard options.indices.contains(from), options.indices.contains(to), from <= to,
              let formatted = try? formattedRange(from: from, to: to) else { return }
        mode = .range
        self.from = from
        self.to = to
        text = formatted
    }

    mutating func apply(text: String) {
        guard isAvailable, let parsed = try? bounds(for: text) else { return }
        if parsed.start == -1 {
            selectAll()
        } else {
            mode = .range
            from = Int(parsed.start)
            to = Int(parsed.end)
            self.text = parsed.text
        }
    }

    /// The conversion ABI still receives positions, even when the form displays nested book numbers.
    func bounds(for text: String) throws -> (start: Int32, end: Int32, text: String) {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (-1, -1, "") }
        let reply = try Self.call(.init(chapters: chapters, text: text))
        guard let start = reply.start, let end = reply.end else { throw ConversionChapterSelection.SelectionError.invalid }
        return (start, end, reply.text)
    }

    func formattedRange(from: Int, to: Int) throws -> String {
        let reply = try Self.call(.init(chapters: chapters, from: from, to: to))
        guard reply.start != nil, reply.end != nil else { throw ConversionChapterSelection.SelectionError.invalid }
        return reply.text
    }

    static func options(fromMetadata data: Data) -> [ConversionChapterOption] {
        struct Metadata: Decodable { let chapters: [Chapter] }
        guard let metadata = try? JSONDecoder().decode(Metadata.self, from: data) else { return [] }
        return (try? call(.init(chapters: metadata.chapters)).options) ?? []
    }

    private var chapters: [Chapter] {
        options.map { Chapter(index: $0.number, name: $0.title, level: $0.level) }
    }

    private struct Chapter: Codable {
        let index: String?
        let name: String?
        let level: Int?
    }

    private struct Request: Encodable {
        let chapters: [Chapter]
        var text: String? = nil
        var from: Int? = nil
        var to: Int? = nil
    }

    private struct Reply: Decodable {
        let start: Int32?
        let end: Int32?
        let text: String
        let options: [ConversionChapterOption]
    }

    private static func call(_ request: Request) throws -> Reply {
        let data = try JSONEncoder().encode(request)
        return try JSONDecoder().decode(Reply.self, from: ConverterFFIAdapter.shared.chapterRangeJSON(request: data))
    }
}
