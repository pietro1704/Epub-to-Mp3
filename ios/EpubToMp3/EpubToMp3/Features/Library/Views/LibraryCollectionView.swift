import Foundation

/// Pure layout metrics for the native library grid. Kept UIKit-free so it
/// is unit-testable off-device.
///
/// Requested density is restored after a temporary width/accessibility constraint.
struct LibraryGridLayoutMetrics: Equatable {
    var spacing: CGFloat = 20
    var sectionInset: CGFloat = 20
    var requestedColumns: Int = 2
    /// Smallest tile a requested density may shrink to. A phone (390 pt) honors 3 columns at ~103 pt and 4 at 72 pt.
    var minimumTileWidth: CGFloat = 72

    func columnCount(forWidth availableWidth: CGFloat, accessibilityText: Bool = false) -> Int {
        guard !accessibilityText else { return 1 }
        let usable = max(0, availableWidth - 2 * sectionInset)
        let fitting = max(1, Int(floor((usable + spacing) / (minimumTileWidth + spacing))))
        return min(max(1, requestedColumns), fitting)
    }

    /// Fill available space after both edge insets and the column gutter.
    func tileWidth(forWidth availableWidth: CGFloat, columns: Int) -> CGFloat {
        let columns = max(1, columns)
        let usable = availableWidth - 2 * sectionInset - spacing * CGFloat(columns - 1)
        let raw = usable / CGFloat(columns)
        return max(raw, 0)
    }
}

#if canImport(UIKit)
import UIKit
import ImageIO

/// The `UICollectionViewController` that owns the diffable data source.
final class LibraryGridController: UICollectionViewController {
    private enum Section { case main }

    private var metrics: LibraryGridLayoutMetrics
    var onOpen: ((BookEntity) -> Void)?
    var onDownload: ((BookEntity) -> Void)?
    var onRemove: ((BookEntity) -> Void)?
    var onChooseLanguage: ((BookEntity) -> Void)?
    var onToggleBackup: ((BookEntity) -> Void)?
    var onChangeCover: ((BookEntity) -> Void)?

    /// id → book, so selection/context callbacks can hand back the entity.
    private var booksByID: [String: BookEntity] = [:]
    private var dataSource: UICollectionViewDiffableDataSource<Section, String>!

    init(metrics: LibraryGridLayoutMetrics) {
        self.metrics = metrics
        super.init(collectionViewLayout: LibraryGridController.makeLayout(metrics: metrics))
    }

    func setRequestedColumns(_ count: Int) {
        guard metrics.requestedColumns != count else { return }
        metrics.requestedColumns = count
        collectionView.setCollectionViewLayout(Self.makeLayout(metrics: metrics), animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func makeLayout(metrics: LibraryGridLayoutMetrics) -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { _, environment in
            let width = environment.container.effectiveContentSize.width
            let accessible = environment.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            let columns = metrics.columnCount(forWidth: width, accessibilityText: accessible)
            let tileWidth = metrics.tileWidth(forWidth: width, columns: columns)
            // The cover uses a 3:2 portrait ratio. Reserve label space so
            // titles never fall outside an estimated collection item.
            let titleFont = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: environment.traitCollection)
            let authorFont = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: environment.traitCollection)
            let factsFont = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: environment.traitCollection)
            let metadataHeight = max(70, titleFont.lineHeight * 2 + authorFont.lineHeight + 8)
                + ceil(factsFont.lineHeight * CGFloat(LibraryBookFacts.maximumWrappedLines)) + 4
            let tileHeight = tileWidth * 1.5 + metadataHeight
            let item = NSCollectionLayoutItem(
                layoutSize: NSCollectionLayoutSize(
                    widthDimension: .absolute(tileWidth),
                    heightDimension: accessible ? .estimated(180) : .fractionalHeight(1.0)
                )
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1.0),
                    heightDimension: accessible ? .estimated(180) : .absolute(tileHeight)
                ),
                subitems: Array(repeating: item, count: columns)
            )
            group.interItemSpacing = .fixed(metrics.spacing)
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = metrics.spacing
            section.contentInsets = NSDirectionalEdgeInsets(
                top: metrics.sectionInset,
                leading: metrics.sectionInset,
                bottom: metrics.sectionInset,
                trailing: metrics.sectionInset
            )
            return section
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.accessibilityLabel = L10n.string("library.bookList")

        if ProcessInfo.processInfo.arguments.contains("-uiTestFixture") {
            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(uiTestLongPress(_:)))
            longPress.minimumPressDuration = 0.45
            longPress.cancelsTouchesInView = true
            collectionView.addGestureRecognizer(longPress)
        }

        let registration = UICollectionView.CellRegistration<BookGridCell, String> {
            [weak self] cell, _, id in
            guard let book = self?.booksByID[id] else { return }
            cell.configure(with: book)
        }
        dataSource = UICollectionViewDiffableDataSource<Section, String>(
            collectionView: collectionView
        ) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(
                using: registration, for: indexPath, item: id
            )
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    @objc
    private func uiTestLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let point = gesture.location(in: collectionView)
        guard let indexPath = collectionView.indexPathForItem(at: point),
              let id = dataSource.itemIdentifier(for: indexPath),
              let book = booksByID[id] else { return }
        onRemove?(book)
    }

    func apply(model: LibraryGridModel, animated: Bool) {
        let books = model.arrangedBooks()
        booksByID = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
        var snapshot = NSDiffableDataSourceSnapshot<Section, String>()
        snapshot.appendSections([.main])
        snapshot.appendItems(books.map(\.id), toSection: .main)
        // Data source may be nil if called before viewDidLoad.
        guard dataSource != nil else { return }
        // Same ids with newer progress or audio must redraw their cards.
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    /// Where a book sits on screen: its cell when shown, else its laid-out frame in the grid.
    func anchor(forBookID id: String) -> (view: UIView, rect: CGRect)? {
        guard dataSource != nil, let indexPath = dataSource.indexPath(for: id) else { return nil }
        if let cell = collectionView.cellForItem(at: indexPath) { return (cell, cell.bounds) }
        guard let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return nil }
        return (collectionView, frame)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource.itemIdentifier(for: indexPath),
              let book = booksByID[id] else { return }
        onOpen?(book)
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath),
              let book = booksByID[id] else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let remove = UIAction(
                title: L10n.string("library.removeBook"),
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { [weak self] _ in
                // Presenting immediately races the context menu's own
                // dismissal transition (still tearing down when this
                // handler fires) and crashes UIKit's appearance-transition
                // bookkeeping. Defer to the next run loop turn so the
                // dismissal finishes first — this is Apple's documented
                // workaround for presenting from a UIAction handler.
                DispatchQueue.main.async { self?.onRemove?(book) }
            }
            let download = UIAction(
                title: L10n.string("library.downloadWholeBook"),
                image: UIImage(systemName: "arrow.down.circle")
            ) { [weak self] _ in
                DispatchQueue.main.async { self?.onDownload?(book) }
            }
            let language = UIAction(title: L10n.string("language.chooseTitle"), image: UIImage(systemName: "globe")) { [weak self] _ in
                DispatchQueue.main.async { self?.onChooseLanguage?(book) }
            }
            let cover = UIAction(title: L10n.string("library.changeCover"), image: UIImage(systemName: "photo")) { [weak self] _ in
                DispatchQueue.main.async { self?.onChangeCover?(book) }
            }
            let excluded = book.excludedFromBackup == true
            let backup = UIAction(
                title: L10n.string(BookBackupExclusion.menuTitleKey(isExcluded: excluded)),
                image: UIImage(systemName: excluded ? "icloud" : "icloud.slash")
            ) { [weak self] _ in
                DispatchQueue.main.async { self?.onToggleBackup?(book) }
            }
            return UIMenu(children: [download, language, cover, backup, remove])
        }
    }
}

/// Off-main-thread cover thumbnail decode + memory-bounded cache, scoped to
/// the library grid tile size. `UIImage(data:)` decodes to the SOURCE
/// resolution (a 3000×3000 cover PNG is a ~36 MB bitmap) synchronously on
/// the main thread inside `CellRegistration`, which fires on every dequeue
/// while scrolling — the single biggest jank + memory source in the grid.
/// `CGImageSourceCreateThumbnailAtIndex` decodes directly at the requested
/// pixel size instead, off the main thread.
enum LibraryCoverThumbnailCache {
    /// ~220pt max tile width (`LibraryGridLayoutMetrics`) × 3x Retina.
    static let maxPixelSize: CGFloat = 660

    private final class ImageCache: @unchecked Sendable {
        private let lock = NSLock()
        private let storage: NSCache<NSString, UIImage> = {
            let cache = NSCache<NSString, UIImage>()
            // Cost-based, not count-based: a 660px-max thumbnail is at most
            // ~1.7 MB decoded; 96 MB bounds the scrolling working set.
            cache.totalCostLimit = 96 * 1024 * 1024
            return cache
        }()

        func image(for key: NSString) -> UIImage? {
            lock.lock()
            defer { lock.unlock() }
            return storage.object(forKey: key)
        }

        func insert(_ image: UIImage, for key: NSString, cost: Int) {
            lock.lock()
            storage.setObject(image, forKey: key, cost: cost)
            lock.unlock()
        }
    }

    private static let cache = ImageCache()

    static func cached(for bookID: String) -> UIImage? {
        cache.image(for: bookID as NSString)
    }

    /// Decodes off the calling thread's actor — call from a background
    /// `Task`, never directly on main.
    static func decode(_ data: Data, bookID: String) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary)
        else { return nil }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
        else { return nil }
        let image = UIImage(cgImage: cgImage)
        let cost = cgImage.width * cgImage.height * 4
        cache.insert(image, for: bookID as NSString, cost: cost)
        return image
    }
}

/// A single book tile: cover image over title/author labels.
final class BookGridCell: UICollectionViewCell {
    private let cover = UIImageView()
    private let title = UILabel()
    private let author = UILabel()
    private let facts = UILabel()
    private var factsTask: Task<Void, Never>?
    private let labels = UIStackView()
    private let stack = UIStackView()
    private var coverWidth: NSLayoutConstraint?
    /// Generation token guarding against a stale async decode landing on a
    /// cell the collection view has since recycled for a different book.
    private var configurationToken = UUID()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.layer.cornerRadius = 8
        cover.backgroundColor = .secondarySystemFill
        cover.setContentHuggingPriority(.defaultLow, for: .vertical)

        title.font = .preferredFont(forTextStyle: .subheadline)
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 2
        title.setContentCompressionResistancePriority(.required, for: .vertical)

        author.font = .preferredFont(forTextStyle: .caption1)
        author.adjustsFontForContentSizeCategory = true
        author.textColor = .label
        author.numberOfLines = 1
        author.setContentCompressionResistancePriority(.required, for: .vertical)

        facts.adjustsFontForContentSizeCategory = true
        facts.textColor = .secondaryLabel
        facts.setContentCompressionResistancePriority(.required, for: .vertical)
        facts.accessibilityIdentifier = "library.book.facts"

        labels.axis = .vertical
        labels.spacing = 4
        labels.addArrangedSubview(title)
        labels.addArrangedSubview(author)
        labels.addArrangedSubview(facts)
        stack.addArrangedSubview(cover)
        stack.addArrangedSubview(labels)
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            cover.heightAnchor.constraint(equalTo: cover.widthAnchor, multiplier: 1.5)
        ])
        coverWidth = cover.widthAnchor.constraint(equalToConstant: 64)
        updateTextLayout()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateTextLayout()
    }

    private func updateTextLayout() {
        let accessible = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        stack.axis = accessible ? .horizontal : .vertical
        stack.alignment = accessible ? .top : .fill
        stack.spacing = accessible ? 12 : 4
        coverWidth?.isActive = accessible
        title.font = .preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection)
        author.font = .preferredFont(forTextStyle: .caption1, compatibleWith: traitCollection)
        facts.font = .preferredFont(forTextStyle: .caption2, compatibleWith: traitCollection)
        facts.numberOfLines = accessible ? 0 : LibraryBookFacts.maximumWrappedLines
        title.numberOfLines = accessible ? 0 : 2
        author.numberOfLines = accessible ? 0 : 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(with book: BookEntity) {
        title.text = book.resolvedTitle
        author.text = book.author
        author.isHidden = (book.author?.isEmpty ?? true)
        accessibilityIdentifier = "library.bookTile.\(book.id)"
        accessibilityLabel = [book.resolvedTitle, book.author]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        showFacts(LibraryBookFacts(book: book))
        factsTask?.cancel()
        factsTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { await LibraryBookFactsReader().facts(for: book) }.value
            guard !Task.isCancelled else { return }
            self?.showFacts(loaded)
        }

        let token = UUID()
        configurationToken = token
        cover.image = UIImage(systemName: "book.closed")
        cover.contentMode = book.displayCoverPNG == nil ? .scaleAspectFit : .scaleAspectFill

        guard let data = book.displayCoverPNG else { return }
        if let hit = LibraryCoverThumbnailCache.cached(for: book.coverCacheKey) {
            cover.image = hit
            return
        }
        Task.detached(priority: .userInitiated) { [bookID = book.coverCacheKey] in
            let decoded = LibraryCoverThumbnailCache.decode(data, bookID: bookID)
            await MainActor.run { [weak self] in
                guard let self, self.configurationToken == token, let decoded else { return }
                self.cover.image = decoded
            }
        }
    }

    private func showFacts(_ value: LibraryBookFacts) {
        let lines = value.lines()
        facts.text = lines.joined(separator: "\n")
        accessibilityValue = lines.joined(separator: ", ")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        factsTask?.cancel()
        facts.text = nil
        configurationToken = UUID()
        cover.image = nil
        title.text = nil
        author.text = nil
    }
}
#endif
