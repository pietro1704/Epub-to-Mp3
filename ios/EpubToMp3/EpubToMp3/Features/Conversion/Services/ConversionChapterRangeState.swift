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
    var text: String { "" }
    /// The chapters the "To" picker offers: none before the chosen "From".
    var toOptions: [ConversionChapterOption] { [] }

    mutating func setOptions(_ options: [ConversionChapterOption], matching text: String) {}
    mutating func selectAll() {}
    mutating func selectRange() {}
    mutating func select(from position: Int) {}
    mutating func select(to position: Int) {}
    mutating func apply(text: String) {}

    /// Chapters of the `chapters` array of the Rust book metadata JSON, in source order.
    static func options(fromMetadata data: Data) -> [ConversionChapterOption] { [] }
}
