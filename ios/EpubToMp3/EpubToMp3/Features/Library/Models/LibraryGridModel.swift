import Foundation

/// Pure, UIKit-free ordering/filtering pipeline for the library grid.
///
/// This is the data-source model that the UIKit `UICollectionView`
/// migration (see `docs/plans/uikit-performance-migration.md`) consumes
/// to build a diffable snapshot. It is deliberately free of SwiftUI and
/// UIKit so it can be unit-tested off-device — the only layer verifiable
/// without a device build. The UIKit view layer stays a thin mapping from
/// `arrangedBooks()` onto `NSDiffableDataSourceSnapshot`.
///
/// Sorting and filtering are shared by the UIKit and AppKit library views:
/// optional tag filter → case-insensitive search over title/author/tags →
/// sort by the selected mode.
struct LibraryGridModel: Equatable {

    enum SortMode: String, CaseIterable, Identifiable {
        case lastPlayed
        case lastOpened
        case title
        case addedDate
        var id: String { rawValue }

        private static let preferenceKey = "library.sortMode.v1"

        static func saved(in defaults: UserDefaults = .standard) -> Self {
            defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .lastPlayed
        }

        func save(in defaults: UserDefaults = .standard) {
            defaults.set(rawValue, forKey: Self.preferenceKey)
        }

        var label: String {
            switch self {
            case .lastPlayed: return L10n.string("library.lastPlayed")
            case .lastOpened: return L10n.string("library.lastOpened")
            case .title: return L10n.string("library.titleSort")
            case .addedDate: return L10n.string("library.dateAdded")
            }
        }
    }

    var books: [BookEntity]
    /// converter-core's recent order; tests may give another converter.
    private let recentOrder: LibraryRecency.Order
    var selectedTag: String?
    var searchQuery: String
    var sortMode: SortMode

    init(
        books: [BookEntity],
        selectedTag: String? = nil,
        searchQuery: String = "",
        sortMode: SortMode = .lastPlayed,
        recentOrder: @escaping LibraryRecency.Order = LibraryRecency.embedded
    ) {
        self.books = books
        self.selectedTag = selectedTag
        self.searchQuery = searchQuery
        self.sortMode = sortMode
        self.recentOrder = recentOrder
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.books == rhs.books && lhs.selectedTag == rhs.selectedTag
            && lhs.searchQuery == rhs.searchQuery && lhs.sortMode == rhs.sortMode
    }

    /// Ordered, filtered books ready to become a diffable snapshot.
    func arrangedBooks() -> [BookEntity] {
        var base = books
        if let tag = selectedTag {
            base = base.filter { $0.tags.contains(tag) }
        }
        let query = searchQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if !query.isEmpty {
            base = base.filter { book in
                book.resolvedTitle.lowercased().contains(query)
                    || (book.author?.lowercased().contains(query) ?? false)
                    || book.tags.contains { $0.lowercased().contains(query) }
            }
        }
        switch sortMode {
        case .lastPlayed:
            // "Recently read or played" is converter-core's order (converter_core::library_order).
            return LibraryRecency(books: base, order: recentOrder).order(base)
        case .lastOpened:
            return base.sorted {
                ($0.lastOpenedAt ?? $0.addedAt) > ($1.lastOpenedAt ?? $1.addedAt)
            }
        case .title:
            return base.sorted {
                $0.resolvedTitle.localizedCompare($1.resolvedTitle) == .orderedAscending
            }
        case .addedDate:
            return base.sorted { $0.addedAt > $1.addedAt }
        }
    }
}

/// converter-core's "Recently read or played" order and each book's read date, through
/// `converter_library_recent_order_json_v1`. Swift keeps no copy of the rule: when the converter
/// library cannot answer, the books keep the given order and none has a read date.
struct LibraryRecency {
    /// The JSON call into converter-core.
    typealias Order = (Data) throws -> Data

    /// The embedded converter-ffi, loaded once.
    static let embedded: Order = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.libraryRecentOrderJSON(request: $0) }
    }()

    private let ids: [String]
    private let readDates: [String: Date]

    init(books: [BookEntity], order: Order = LibraryRecency.embedded) {
        struct Entry: Encodable {
            let id: String
            let addedAt: Double
            let lastOpenedAt: Double?
            let lastPlayedAt: Double?
        }
        struct Request: Encodable { let books: [Entry] }
        struct Response: Decodable {
            let ids: [String]
            let lastReadAt: [String: Double]
        }
        func millis(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }
        let request = Request(books: books.map {
            Entry(id: $0.id, addedAt: millis($0.addedAt),
                  lastOpenedAt: $0.lastOpenedAt.map(millis), lastPlayedAt: $0.lastPlayedAt.map(millis))
        })
        do {
            let response = try JSONDecoder().decode(Response.self, from: order(JSONEncoder().encode(request)))
            ids = response.ids
            readDates = response.lastReadAt.mapValues { Date(timeIntervalSince1970: $0 / 1000) }
        } catch {
            NSLog("Library recent order unavailable: %@", error.localizedDescription)
            ids = books.map(\.id)
            readDates = [:]
        }
    }

    /// `books`, most recent first.
    func order(_ books: [BookEntity]) -> [BookEntity] {
        let byID = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    /// When the book was last opened or played; nil when it never was, even if it was added again.
    func lastReadAt(_ bookID: String) -> Date? { readDates[bookID] }
}
