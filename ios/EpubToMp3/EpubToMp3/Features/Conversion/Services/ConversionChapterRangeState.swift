import Foundation

/// One chapter the manual conversion form can pick as a range bound.
struct ConversionChapterOption: Equatable {
    /// Zero-based source position, the unit the chapter text field uses.
    let position: Int
    /// The book's own chapter number such as `3` or `2.1`.
    let number: String
    let title: String
    /// Nesting depth of the chapter in the book's contents; zero for top level.
    let level: Int

    /// Number and title without any nesting indentation.
    var menuTitle: String { title.isEmpty ? number : "\(number)  \(title)" }

    /// Menu depth, capped so deep books keep their titles readable.
    var indentation: Int { min(level, 4) }

    /// `menuTitle` with nested chapters indented one em space per level, for menus without item indentation.
    var displayTitle: String { String(repeating: "\u{2003}", count: indentation) + menuTitle }
}

/// The print-dialog style chapter selection ("All" or "From ... To ...") behind the manual
/// conversion form. It mirrors the chapter text field: `text` is what the field holds, and
/// `apply(text:)` reads a typed value back into the pickers.
struct ConversionChapterRangeState: Equatable {
    enum Mode: Equatable { case all, range }

    private(set) var options: [ConversionChapterOption] = []
    private(set) var mode: Mode = .all
    private(set) var from = 0
    private(set) var to = 0

    var isAvailable: Bool { !options.isEmpty }

    /// What the chapter text field holds: empty for every chapter, `N` or `A-B` otherwise.
    var text: String {
        guard mode == .range, isAvailable else { return "" }
        return from == to ? "\(from)" : "\(from)-\(to)"
    }

    /// The chapters the "To" picker offers: none before the chosen "From".
    var toOptions: [ConversionChapterOption] { options.filter { $0.position >= from } }

    /// Replaces the book's chapters and adopts the range already typed, when the new book has it.
    mutating func setOptions(_ options: [ConversionChapterOption], matching text: String) {
        self.options = options
        mode = .all
        from = 0
        to = max(options.count - 1, 0)
        apply(text: text)
    }

    mutating func selectAll() { mode = .all }

    mutating func selectRange() {
        guard isAvailable else { return }
        mode = .range
    }

    mutating func select(from position: Int) {
        guard isAvailable, options.indices.contains(position) else { return }
        mode = .range
        from = position
        to = max(to, position)
    }

    mutating func select(to position: Int) {
        guard isAvailable, options.indices.contains(position), position >= from else { return }
        mode = .range
        to = position
    }

    /// Reads a typed value into the pickers. Text that is not a valid range of this book changes nothing.
    mutating func apply(text: String) {
        guard isAvailable, let bounds = try? ConversionChapterSelection.parse(text) else { return }
        if bounds.start == -1 && bounds.end == -1 {
            mode = .all
            return
        }
        guard options.indices.contains(Int(bounds.start)), options.indices.contains(Int(bounds.end)) else { return }
        mode = .range
        from = Int(bounds.start)
        to = Int(bounds.end)
    }

    /// Chapters of the `chapters` array of the Rust book metadata JSON, in source order.
    static func options(fromMetadata data: Data) -> [ConversionChapterOption] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chapters = root["chapters"] as? [[String: Any]] else { return [] }
        return chapters.enumerated().map { offset, chapter in
            let number = (chapter["index"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "\(offset + 1)"
            return ConversionChapterOption(
                position: offset, number: number,
                title: (chapter["name"] as? String) ?? "",
                level: max((chapter["level"] as? Int) ?? 0, 0))
        }
    }
}
