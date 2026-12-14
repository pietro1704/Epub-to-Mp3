import Foundation
import Combine


/// Owns the user's personal book library. The library is **disk-first**
/// — every book is an EPUB the user picked themselves; the backend is
/// not the source of truth. We persist a small JSON index in
/// `UserDefaults` so the library survives reinstalls less than restarts;
/// for a real shipping app this would migrate to a SQLite store.
///
/// Imported books are copied into the app-owned library directory and
/// represented by a durable bookmark. The original picker URL is only
/// accessed during import or one-time migration of legacy entries.
///
/// Persistence target: the App Group suite (`group.com.pietrocode.epubtomp3`)
/// is used when available — this lets the WidgetKit extension (`EpubToMp3Widget`)
/// read the same `"library.books.v1"` key without IPC. Falls back to
/// `.standard` on simulators without a provisioned group and in unit tests.
final class LibraryStore: ObservableObject {
    private let indexPersistence: LibraryIndexPersistence
    private let importDirectory: URL?
    private let startupTiming: AppStartupTiming
    private var removalGenerations: [String: Int] = [:]

    @Published private(set) var books: [BookEntity] = []

    #if DEBUG
    /// In memory only: no file is imported and nothing is persisted.
    func showUITestPlaceholderBook() {
        books = [BookEntity(id: "ui-test-book", title: "UI Test Book", bookmark: Data(),
                            displayFilename: "UI Test Book.epub", addedAt: Date())]
    }
    #endif
    @Published private(set) var loadError: String?
    /// A missing index is a valid empty library; decode failure leaves membership unknown.
    private(set) var hasLoadedSuccessfully = false

    private let defaultsKey: String
    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let importBookmarkCreator: @Sendable (URL) throws -> Data

    /// App Group suite identifier — must match the entitlement and the
    /// widget provider's `appGroupID` constant.
    static let appGroupID = "group.com.pietrocode.epubtomp3"

    init(
        defaults: UserDefaults? = nil,
        defaultsKey: String = "library.books.v1",
        fileManager: FileManager = .default,
        importDirectory: URL? = nil,
        indexEncoder: @escaping @Sendable ([BookEntity]) throws -> Data = { try JSONEncoder().encode($0) },
        importBookmarkCreator: @escaping @Sendable (URL) throws -> Data = { try LibraryBookmarkAccess.makeBookmark(for: $0) },
        startupTiming: AppStartupTiming = .shared
    ) {
        // Prefer the App Group suite so the WidgetKit extension can
        // share the same UserDefaults store. Falls back to `.standard`
        // when the group container is not provisioned (simulator without
        // entitlements, unit tests).
        let resolvedDefaults: UserDefaults
        if let explicit = defaults {
            resolvedDefaults = explicit
        } else if let group = UserDefaults(suiteName: Self.appGroupID) {
            resolvedDefaults = group
        } else {
            resolvedDefaults = .standard
        }
        self.defaults = resolvedDefaults
        self.defaultsKey = defaultsKey
        self.fileManager = fileManager
        self.importBookmarkCreator = importBookmarkCreator
        self.importDirectory = importDirectory
        self.startupTiming = startupTiming
        self.indexPersistence = LibraryIndexPersistence(defaults: resolvedDefaults, key: defaultsKey,
                                                       encoder: indexEncoder)
        // UI tests install a deterministic fixture immediately after app
        // launch. Skip decoding the user's persisted library in that mode:
        // it can contain large cover payloads and makes launch timing and
        // accessibility tests depend on unrelated local state.
        if !ProcessInfo.processInfo.arguments.contains("-uiTestFixture") {
            // The persisted index is intentionally small; decode synchronously
            // during construction so a mutable ObservableObject is never sent
            // across an actor boundary while it is being initialized.
            loadSync()
        }
    }

    /// Synchronous on-actor load. Used by test/preview inits where the
    /// caller passed a specific `UserDefaults` and expects the books
    /// array to be hydrated before control returns.
    private func loadSync() {
        startupTiming.measure(.libraryDecodeApply) {
            apply(LibraryIndexCodec.decode(data: defaults.data(forKey: defaultsKey)))
        }
    }

    private func apply(_ outcome: LibraryIndexCodec.DecodeOutcome) {
        switch outcome {
        case .success(let (books, needsPersist)):
            hasLoadedSuccessfully = true
            self.books = books
            // Drawn in memory only: opening the library never writes the index by itself.
            if needsPersist { persist() } else { drawMissingCovers() }
        case .failure(let error):
            self.loadError = error
        case .empty:
            hasLoadedSuccessfully = true
        }
    }

    // MARK: - CRUD

    /// Import a new book from a file picker URL. The URL must be
    /// "fresh" — i.e. the caller already received it from a sandboxed
    /// `fileImporter`/`UIDocumentPickerViewController`. We:
    ///
    /// 1. Read enough of the file to compute a content hash (the id).
    /// 2. Copy the file into the app-owned library directory.
    /// 3. Persist a bookmark to that durable copy.
    /// 4. Best-effort parse title/author/cover from EPUB metadata.
    /// 5. De-dupe — if the same content hash is already in the library,
    ///    refresh its bookmark + filename and skip the rest.
    @discardableResult
    func importBook(from url: URL) throws -> BookEntity {
        try requireLoadedCatalog()
        // Compatibility for synchronous, non-batch callers. Batch UI imports use
        // importBooks(from:) so waiting for this serial worker never blocks UI.
        let prepared = try LibraryImportExecutor.performSync {
            try LibraryImportPreparation.prepare(from: url, fileManager: fileManager, importDirectory: importDirectory,
                                                 bookmarkCreator: importBookmarkCreator)
        }
        let baseline = books.first(where: { $0.id == prepared.book.id })
        let book = Self.mergeImport(prepared, baseline: baseline, into: &books)
        persist()
        // This legacy blocking API retains its immediate-reload contract.
        try flushPersistenceSync()
        return book
    }

    /// A batch performs one preparation at a time, then merges and persists once.
    /// Only value snapshots cross the worker boundary, never this mutable store.
    @MainActor
    func importBooks(from urls: [URL]) async -> [ImportOutcome] {
        guard hasLoadedSuccessfully else {
            return urls.map { ImportOutcome(url: $0, book: nil, error: unavailableCatalogError.localizedDescription) }
        }
        let baseline = books.reduce(into: [String: BookEntity]()) { $0[$1.id] = $1 }
        let removals = removalGenerations
        let resources = ImportResources(fileManager: fileManager, defaults: nil)
        let directory = importDirectory
        let bookmarkCreator = importBookmarkCreator
        var prepared: [(URL, Result<PreparedLibraryImport, Error>)] = []
        for url in urls {
            do {
                try Task.checkCancellation()
                let value = try await LibraryImportExecutor.perform {
                    try LibraryImportPreparation.prepare(from: url, fileManager: resources.fileManager,
                                                         importDirectory: directory, bookmarkCreator: bookmarkCreator)
                }
                prepared.append((url, .success(value)))
            } catch {
                prepared.append((url, .failure(error)))
            }
        }
        var changed = false
        var mergedBooks = books
        let outcomes = prepared.map { url, result -> ImportOutcome in
            switch result {
            case .success(let value):
                guard !Task.isCancelled, removalGenerations[value.book.id] == removals[value.book.id] else {
                    return ImportOutcome(url: url, book: nil, error: "Import was cancelled or the book was removed during preparation.")
                }
                let book = Self.mergeImport(value, baseline: baseline[value.book.id], into: &mergedBooks)
                changed = true
                return ImportOutcome(url: url, book: book, error: nil)
            case .failure(let error):
                return ImportOutcome(url: url, book: nil, error: error.localizedDescription)
            }
        }
        if changed {
            let previousBooks = books
            books = mergedBooks
            persist()
            do {
                // Inbox callers may delete their source only after this task
                // completes with a published and committed durable index entry.
                try await flushPersistence()
            } catch {
                let publishedBooks = mergedBooks
                var rolledBackBooks = books
                var didRollback = false
                let importedIDs = Set(outcomes.compactMap { $0.book?.id })
                for bookID in importedIDs {
                    guard let published = publishedBooks.first(where: { $0.id == bookID }),
                          let currentIndex = rolledBackBooks.firstIndex(where: { $0.id == bookID }),
                          rolledBackBooks[currentIndex] == published else {
                        continue
                    }
                    if let previous = previousBooks.first(where: { $0.id == bookID }) {
                        rolledBackBooks[currentIndex] = previous
                    } else {
                        rolledBackBooks.remove(at: currentIndex)
                    }
                    didRollback = true
                }
                if didRollback {
                    books = rolledBackBooks
                    persist()
                }
                return outcomes.map { outcome in
                    guard outcome.book != nil else { return outcome }
                    return ImportOutcome(url: outcome.url, book: nil,
                                         error: "Library persistence failed: \(error.localizedDescription)")
                }
            }
        }
        return outcomes
    }

    @MainActor
    func importBookAsync(from url: URL) async throws -> BookEntity {
        let outcomes = await importBooks(from: [url])
        guard let outcome = outcomes.first, let book = outcome.book else {
            throw NSError(domain: "LibraryStore", code: 6,
                          userInfo: [NSLocalizedDescriptionKey: outcomes.first?.error ?? "Book import failed."])
        }
        return book
    }

    private static func mergeImport(_ prepared: PreparedLibraryImport, baseline: BookEntity?, into books: inout [BookEntity]) -> BookEntity {
        let incoming = prepared.book
        if let existingIndex = books.firstIndex(where: { $0.id == incoming.id }) {
            var existing = books[existingIndex]
            existing.bookmark = incoming.bookmark
            existing.fileType = incoming.fileType
            // Adding the book again moves it first; it was not opened, so it gets no read date.
            existing.addedAt = Date()
            if existing.title == baseline?.title, let title = prepared.metadataTitle, !title.isEmpty {
                existing.title = title
            }
            if existing.author == baseline?.author {
                if let author = prepared.metadataAuthor, !author.isEmpty { existing.author = author }
                else if LibraryIndexCodec.isParserErrorText(existing.author ?? "") { existing.author = nil }
            }
            if existing.coverPNG == baseline?.coverPNG, existing.coverPNG == nil, let cover = incoming.coverPNG {
                existing.coverPNG = cover
                existing.pdfCoverVersion = incoming.pdfCoverVersion
            }
            books[existingIndex] = existing
            return existing
        }
        books.append(incoming)
        return incoming
    }

    /// Remove a book from the library. Does NOT delete the underlying
    /// file (the user may want it back).
    func remove(id: String) {
        guard hasLoadedSuccessfully else { return }
        removalGenerations[id, default: 0] += 1
        ReaderProgressStore.evict(bookId: id)
        books.removeAll { $0.id == id }
        persist()
    }

    func recordPlayback(of bookID: String, at date: Date = Date()) {
        guard let index = books.firstIndex(where: { $0.id == bookID }),
              books[index].lastPlayedAt.map({ $0 < date }) ?? true else { return }
        books[index].lastPlayedAt = date
        persist()
    }

    func playbackSpeed(of bookID: String) -> Float? {
        books.first(where: { $0.id == bookID })?.playbackSpeed
    }

    func setPlaybackSpeed(_ speed: Float?, of bookID: String) {
        guard let index = books.firstIndex(where: { $0.id == bookID }),
              books[index].playbackSpeed != speed else { return }
        books[index].playbackSpeed = speed
        persist()
        // A speed chosen just before the app is killed must still be on disk.
        Task { try? await flushPersistence() }
    }

    /// "Don't include in the iCloud backup" for one book: converter-core decides what is stored, the book's
    /// own file gets the attribute, and the entry is saved. The file resolves through the book's bookmark unless given.
    func setBackupExcluded(_ excluded: Bool, of bookID: String, file: URL? = nil,
                           policy: BookBackupExclusion = BookBackupExclusion()) throws {
        guard let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        let url = try file ?? LibraryBookmarkAccess.resolve(books[index], fileManager: fileManager,
                                                            importDirectory: importDirectory).url
        books[index] = try policy.apply(excluded, to: books[index], file: url)
        persist()
    }

    func update(_ book: BookEntity) {
        guard let i = books.firstIndex(where: { $0.id == book.id }) else { return }
        var updated = book
        updated.lastPlayedAt = books[i].lastPlayedAt
        updated.playbackSpeed = books[i].playbackSpeed
        books[i] = updated
        persist()
    }

    func installUITestFixtureIfRequested(arguments: [String] = ProcessInfo.processInfo.arguments) {
        guard arguments.contains("-uiTestFixture") else { return }
        // The reader replaces this metadata-only entry with an in-memory
        // payload before attempting bookmark resolution. Keeping the fixture
        // in code avoids coupling every UI test to a binary EPUB resource in
        // the app bundle, which previously made the entire suite silently
        // skip when that resource was not packaged.
        var fixtures = [
            BookEntity(
                id: "ui-test-book",
                title: "UI Test Book",
                author: "UI Test Author",
                bookmark: Data(),
                displayFilename: "ui-test-book.epub",
                addedAt: .distantPast,
                fileType: .epub
            )
        ]
        #if DEBUG
        if arguments.contains("-uiTestSecondBook") {
            fixtures.append(BookEntity(
                id: "ui-test-book-2", title: "UI Test Book Two", author: "UI Test Author",
                bookmark: Data(), displayFilename: "ui-test-book-2.epub", addedAt: .distantPast, fileType: .epub
            ))
        }
        // A kept-state relaunch must not lose what the fixture books already remember.
        // Fixture launches skip loading the saved index, so read it directly.
        // The index codec drops entries without a bookmark, which is every fixture book.
        let saved = defaults.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode([BookEntity].self, from: $0) } ?? []
        for index in fixtures.indices {
            fixtures[index].playbackSpeed = saved.first { $0.id == fixtures[index].id }?.playbackSpeed
        }
        #endif
        books = fixtures
        loadError = nil
        hasLoadedSuccessfully = true
    }

    /// Resolve the bookmark to a file URL the caller can read. Marks
    /// `lastOpenedAt = now` as a side effect so the Library can sort by
    /// "recently opened".
    ///
    /// Throws when the bookmark is missing or empty (preview fixtures,
    /// or an iOS import where bookmark creation failed). Without this
    /// guard, `URL(resolvingBookmarkData: Data())` raises
    /// `fatalError` inside libswiftCore — which is exactly what was
    /// crashing the native UI preview.
    func openBookFile(
        id: String,
        startSecurityScope: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
        stopSecurityScope: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
    ) throws -> URL {
        guard let i = books.firstIndex(where: { $0.id == id }) else {
            throw NSError(domain: "LibraryStore", code: 404,
                          userInfo: [NSLocalizedDescriptionKey: L10n.string("library.error.notFound")])
        }
        guard !books[i].bookmark.isEmpty else {
            throw NSError(
                domain: "LibraryStore",
                code: 410,
                userInfo: [NSLocalizedDescriptionKey:
                    L10n.string("library.error.reimport", books[i].displayFilename)]
            )
        }
        // Try security-scoped resolution first (matches a sandboxed
        // signed build); fall back to a plain resolution so unsigned
        // Debug runs still work after switching configs.
        let resolved = try LibraryBookmarkAccess.resolve(books[i], fileManager: fileManager,
                                                         importDirectory: importDirectory)
        let stale = resolved.stale
        var url = resolved.url
        #if os(macOS)
        if !LibraryImportFiles.isAppOwnedLibraryURL(url, baseDirectory: importDirectory) {
            // Migrate books imported by older builds. Keep the security scope
            // alive only for the copy operation, then use the internal copy
            // for every subsequent open.
            // Migration changes the returned URL, not the resource whose access we own.
            let sourceURL = url
            let started = startSecurityScope(sourceURL)
            defer { if started { stopSecurityScope(sourceURL) } }
            let durableURL = try LibraryImportFiles.persistImportedFileForLibrary(
                originalURL: sourceURL,
                id: books[i].id,
                fileType: books[i].fileType,
                fileManager: fileManager,
                baseDirectory: importDirectory
            )
            books[i].bookmark = try LibraryBookmarkAccess.makeBookmark(for: durableURL)
            url = durableURL
        } else if stale, let fresh = try? LibraryBookmarkAccess.makeBookmark(for: url) {
            books[i].bookmark = fresh
        }
        #else
        if stale, let fresh = try? LibraryBookmarkAccess.makeBookmark(for: url) {
            books[i].bookmark = fresh
        }
        #endif
        books[i].lastOpenedAt = Date()
        persist()
        return url
    }

    #if os(macOS)
    /// Re-renders PDF covers stored before the upright renderer. Opening a book
    /// refreshes its cover too, but a book that is never reopened would keep its
    /// mirrored legacy cover in the grid. Rendering runs on the import worker;
    /// metadata edits, removals and re-imports made meanwhile stay authoritative.
    @MainActor
    func refreshLegacyPdfCovers() async {
        let stale = books.filter {
            $0.fileType == .pdf && ($0.pdfCoverVersion ?? 0) < PdfMetadataReader.coverVersion
        }
        for snapshot in stale {
            guard !Task.isCancelled else { return }
            let removalGeneration = removalGenerations[snapshot.id, default: 0]
            guard let cover = try? await LibraryImportExecutor.perform({
                LibraryBookOpening.refreshedLegacyCover(for: snapshot)
            }), let index = books.firstIndex(where: { $0.id == snapshot.id }),
                  removalGenerations[snapshot.id, default: 0] == removalGeneration,
                  books[index].bookmark == snapshot.bookmark,
                  books[index].coverPNG == snapshot.coverPNG,
                  books[index].pdfCoverVersion == snapshot.pdfCoverVersion else { continue }
            books[index].coverPNG = cover
            books[index].pdfCoverVersion = PdfMetadataReader.coverVersion
            persist()
        }
    }
    #endif

    /// Reader opening prepares bookmark resolution and legacy file migration on
    /// the serial I/O worker. Publish only after cancellation and entry identity
    /// checks; metadata edits made while waiting remain authoritative.
    /// Pass `markingRead: false` when the file is only inspected, converted or downloaded.
    @MainActor
    func openBookFileAsync(id: String, markingRead: Bool = true) async throws -> URL {
        guard let initialIndex = books.firstIndex(where: { $0.id == id }) else {
            throw NSError(domain: "LibraryStore", code: 404,
                          userInfo: [NSLocalizedDescriptionKey: L10n.string("library.error.notFound")])
        }
        let bookmark = books[initialIndex].bookmark
        guard !bookmark.isEmpty else {
            throw NSError(
                domain: "LibraryStore",
                code: 410,
                userInfo: [NSLocalizedDescriptionKey:
                    L10n.string("library.error.reimport", books[initialIndex].displayFilename)]
            )
        }

        let snapshot = books[initialIndex]
        let removalGeneration = removalGenerations[id, default: 0]
        let resources = ImportResources(fileManager: fileManager, defaults: nil)
        let directory = importDirectory
        try Task.checkCancellation()
        let prepared = try await LibraryImportExecutor.perform {
            try LibraryBookOpening.prepare(snapshot, fileManager: resources.fileManager, importDirectory: directory)
        }
        do {
            try Task.checkCancellation()
            guard let currentIndex = books.firstIndex(where: { $0.id == id }) else {
                throw NSError(domain: "LibraryStore", code: 404,
                              userInfo: [NSLocalizedDescriptionKey: L10n.string("library.error.removedWhileOpening")])
            }
            guard removalGenerations[id, default: 0] == removalGeneration,
                  books[currentIndex].bookmark == bookmark,
                  books[currentIndex].fileType == snapshot.fileType else {
                throw NSError(domain: "LibraryStore", code: 409,
                              userInfo: [NSLocalizedDescriptionKey: L10n.string("library.error.changedWhileOpening")])
            }
            if let fresh = prepared.bookmark { books[currentIndex].bookmark = fresh }
            if let cover = prepared.refreshedCover,
               books[currentIndex].coverPNG == snapshot.coverPNG,
               books[currentIndex].pdfCoverVersion == snapshot.pdfCoverVersion {
                books[currentIndex].coverPNG = cover
                books[currentIndex].pdfCoverVersion = PdfMetadataReader.coverVersion
            }
            if markingRead { books[currentIndex].lastOpenedAt = Date() }
            persist()
            return prepared.url
        } catch {
            // Discard only this unpublished opening's directory, never source/user data
            // or a durable file created by a concurrent import/open.
            try await LibraryImportExecutor.perform { prepared.discard(using: resources.fileManager) }
            throw error
        }
    }

    // MARK: - Tags

    var allTags: [String] {
        Array(Set(books.flatMap { $0.tags })).sorted()
    }

    func recordConversion(jobId: String, for bookId: String, cachedOffline: Bool = false) {
        guard let index = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[index].lastJobId = jobId
        books[index].cachedOffline = cachedOffline
        persist()
    }

    // MARK: - Persistence

    private func persist() {
        guard hasLoadedSuccessfully else { return }
        drawMissingCovers()
        indexPersistence.enqueue(books)
    }

    private static func lacksCover(_ book: BookEntity) -> Bool { book.displayCoverPNG == nil }

    /// Every saved book has something to show; each cover is drawn once.
    private func drawMissingCovers() {
        let missing = books.indices.filter { Self.lacksCover(books[$0]) }
        guard !missing.isEmpty else { return }
        let converter = ConverterFFIAdapter.shared
        var drawn = books
        for index in missing {
            guard let cover = try? converter.filenameCover(for: drawn[index].displayFilename) else { continue }
            drawn[index].generatedCoverPNG = FilenameCoverRenderer.png(cover)
        }
        books = drawn
    }

    private var unavailableCatalogError: NSError {
        NSError(domain: "LibraryStore", code: 8, userInfo: [NSLocalizedDescriptionKey:
            L10n.string("library.error.savedLibraryUnavailable")])
    }

    private func requireLoadedCatalog() throws {
        guard hasLoadedSuccessfully else { throw unavailableCatalogError }
    }

    /// Flushes submissions preceding this call without blocking the main actor.
    /// UserDefaults acceptance is not an fsync or power-loss durability guarantee.
    func flushPersistence() async throws {
        try requireLoadedCatalog()
        try await indexPersistence.flush()
    }

    /// For synchronous compatibility callers/tests or a termination hook only.
    /// Interactive mutation paths must never wait on this barrier.
    func flushPersistenceSync() throws {
        try requireLoadedCatalog()
        try indexPersistence.flushSync()
    }

    // MARK: - Durable import storage


}
