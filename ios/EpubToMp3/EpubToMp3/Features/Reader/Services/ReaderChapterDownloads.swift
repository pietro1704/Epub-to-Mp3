import Foundation

/// Keeps explicit chapter downloads separate from listening transport.
@MainActor
final class ReaderChapterDownloads {
    /// Whether a requested download is still being prepared.
    var onBusyChange: ((Bool) -> Void)?
    /// A failure to show, as title and message.
    var onError: ((String, String) -> Void)?
    /// The current request moved to another chapter or one chapter failed.
    var onProgressChange: (() -> Void)?
    var isBusy: Bool { task != nil }
    /// Chapters being prepared or that failed in the current or last request.
    private(set) var chapterStates: [Int: LocalAudioArtifactStore.ArtifactState] = [:]
    private var requestedCount = 0
    private var handledCount = 0
    /// What the contents show while a request runs, with a count when it has several chapters.
    var statusText: String? {
        guard isBusy else { return nil }
        return requestedCount > 1
            ? L10n.string("toc.audioPreparingProgress", min(handledCount + 1, requestedCount), requestedCount)
            : L10n.string("toc.audioPreparing")
    }
    private struct Observer {
        weak var owner: AnyObject?
        let onChange: () -> Void
        let onError: (String, String) -> Void
    }

    private static var sharedByBookID: [String: ReaderChapterDownloads] = [:]

    /// One shared download coordinator per book so closing and reopening contents
    /// (or switching between the reader and the full player) observes the same active run.
    static func shared(
        book: BookEntity,
        library: LibraryStore,
        settings: AppSettings,
        snapshot: JobSnapshot?
    ) -> ReaderChapterDownloads {
        if let existing = sharedByBookID[book.id] {
            existing.refreshContext(book: book, library: library, settings: settings, snapshot: snapshot)
            return existing
        }
        let created = ReaderChapterDownloads(book: book, library: library, settings: settings, snapshot: snapshot)
        sharedByBookID[book.id] = created
        return created
    }

    var bookID: String { book.id }
    private var book: BookEntity
    private var library: LibraryStore
    private var settings: AppSettings
    private var snapshot: JobSnapshot?
    private var task: Task<Void, Never>?
    private var activeRemovals = 0
    private var observers: [Observer] = []

    init(book: BookEntity, library: LibraryStore, settings: AppSettings, snapshot: JobSnapshot?) {
        self.book = book
        self.library = library
        self.settings = settings
        self.snapshot = snapshot
    }

    private func refreshContext(book: BookEntity, library: LibraryStore, settings: AppSettings, snapshot: JobSnapshot?) {
        self.book = book
        self.library = library
        self.settings = settings
        if let snapshot { self.snapshot = snapshot }
    }

    /// Registers a UI observer weakly tied to `owner` and immediately delivers the current state.
    func observe(
        owner: AnyObject,
        onChange: @escaping () -> Void,
        onError: @escaping (String, String) -> Void
    ) {
        observers.removeAll { $0.owner == nil || $0.owner === owner }
        observers.append(Observer(owner: owner, onChange: onChange, onError: onError))
        onChange()
    }

    func start(_ indices: [Int]) {
        guard task == nil, activeRemovals == 0 else { return }
        let chapters = Set(indices.filter { $0 >= 0 }).sorted()
        guard !chapters.isEmpty else { return }
        chapterStates = Dictionary(uniqueKeysWithValues: chapters.map { ($0, .generating) })
        requestedCount = chapters.count
        handledCount = 0
        task = Task {
            defer {
                task = nil
                chapterStates = chapterStates.filter { $0.value == .failed }
                notifyBusy(false)
            }
            do {
                try Task.checkCancellation()
                var bookURL: URL?
                var hasSecurityScope = false
                defer { if hasSecurityScope { bookURL?.stopAccessingSecurityScopedResource() } }
                // The book's language decides the narration (cached analysis), like a listening request.
                let options = try await LanguageModelPlayback.conversionOptions(
                    for: book, settings: settings, dependencies: .live(library: library))
                var firstFailure: Error?
                for index in chapters {
                    try Task.checkCancellation()
                    guard library.books.contains(where: { $0.id == book.id }) else { return }
                    setState(.generating, chapter: index)
                    do {
                        var kept = try await keepLocalChapter(index)
                        if !kept { kept = try await keepConvertedChapter(index) }
                        if !kept {
                            guard let position = Int32(exactly: index) else { throw CocoaError(.fileReadCorruptFile) }
                            if bookURL == nil {
                                let file = try await library.openBookFileAsync(id: book.id, markingRead: false)
                                bookURL = file
                                hasSecurityScope = file.startAccessingSecurityScopedResource()
                            }
                            guard let bookURL else { throw CocoaError(.fileNoSuchFile) }
                            try await convert(position, bookURL: bookURL, options: options)
                        }
                        handledCount += 1
                        setState(nil, chapter: index)
                    } catch {
                        // Only a cancelled request stops here: one bad chapter must not stop the ones after it.
                        if error is CancellationError || Task.isCancelled { throw CancellationError() }
                        firstFailure = firstFailure ?? error
                        handledCount += 1
                        setState(.failed, chapter: index)
                    }
                }
                if let firstFailure { report(firstFailure) }
            } catch is CancellationError {
                chapterStates = chapterStates.filter { $0.value == .failed }
                return
            } catch {
                guard !Task.isCancelled else { return }
                report(error)
            }
        }
        notifyBusy(true)
    }

    private func setState(_ state: LocalAudioArtifactStore.ArtifactState?, chapter: Int) {
        chapterStates[chapter] = state
        notifyProgress()
    }

    private func notifyBusy(_ busy: Bool) {
        onBusyChange?(busy)
        notifyObservers()
    }

    private func notifyProgress() {
        onProgressChange?()
        notifyObservers()
    }

    private func notifyObservers() {
        observers.removeAll { $0.owner == nil }
        for observer in observers where observer.owner != nil {
            observer.onChange()
        }
    }

    private func convert(_ position: Int32, bookURL: URL, options: ConversionOptions) async throws {
        let index = Int(position)
        let control = try RustConversionCoordinator.makePlaybackControl()
        let result = try await withTaskCancellationHandler {
            try await RustConversionCoordinator.executeStreaming(
                bookURL: bookURL, jobID: UUID().uuidString, chapterStart: position,
                chapterEnd: position, control: control, options: options,
                onProgress: nil, onChapterCompleted: nil, onAudioChunk: nil)
        } onCancel: { control.cancel() }
        try Task.checkCancellation()
        guard library.books.contains(where: { $0.id == book.id }),
              let chapter = try result.snapshot().playableChapters.first(where: { $0.index == index }),
              let source = chapter.downloadUrl.flatMap({ AudiobookChapterTransfer.resolve(path: $0, base: nil) }),
              source.isFileURL else { throw CocoaError(.fileReadCorruptFile) }
        try await keep(source, chapter: chapter)
    }

    private func keepLocalChapter(_ index: Int) async throws -> Bool {
        if let local = try await LocalAudioArtifactStore.shared.playableSnapshot(
            bookID: book.id, engine: "local", voice: "auto", language: nil),
           try await keepChapter(in: local, index: index) { return true }
        guard let snapshot, let owner = await RetainedAudioOwner.resolve(snapshot),
              owner.bookID == book.id, owner.indexBase == 0 else { return false }
        return try await keepChapter(in: snapshot, index: index)
    }

    /// Audio of a finished conversion of this book, such as one started from the Convert tab.
    private func keepConvertedChapter(_ index: Int) async throws -> Bool {
        let outputs = RustConversionOutputStore.shared
        var converterMap: ReaderConversionChapterMap??
        for jobID in await outputs.jobIDs(bookID: book.id) {
            guard let owner = await outputs.recordedOwner(ofJob: jobID),
                  let converted = RustConversionCoordinator.persistedSnapshot(jobID: jobID) else { continue }
            var position = index
            if !owner.usesReaderAxis {
                // The job numbers chapters as the converter does: translate, or leave it alone.
                if converterMap == nil {
                    let file = try await library.openBookFileAsync(id: book.id, markingRead: false)
                    let scoped = file.startAccessingSecurityScopedResource()
                    defer { if scoped { file.stopAccessingSecurityScopedResource() } }
                    converterMap = await Task.detached { RustConversionCoordinator.converterChapterMap(bookURL: file) }.value
                }
                guard let map = converterMap ?? nil, let core = try? map.corePosition(for: index) else { continue }
                position = core
            }
            if try await keepChapter(in: converted, index: position, readerIndex: index) { return true }
        }
        return false
    }

    private func keepChapter(in snapshot: JobSnapshot, index: Int, readerIndex: Int? = nil) async throws -> Bool {
        guard let chapter = snapshot.playableChapters.first(where: { $0.index == index && ($0.textOffset ?? 0) == 0 }),
              let source = chapter.downloadUrl.flatMap({ AudiobookChapterTransfer.resolve(path: $0, base: nil) }),
              source.isFileURL, FileManager.default.fileExists(atPath: source.path) else { return false }
        try await keep(source, chapter: chapter, readerIndex: readerIndex)
        return true
    }

    private func keep(_ source: URL, chapter: JobSnapshot.Chapter, readerIndex: Int? = nil) async throws {
        _ = try await LocalAudioArtifactStore.shared.retainDownload(from: source, request: .init(
            bookID: book.id, bookTitle: book.resolvedTitle, author: book.author,
            chapterIndex: readerIndex ?? chapter.index, chapterTitle: chapter.displayTitle,
            textOffset: max(0, chapter.textOffset ?? 0)), requireVisibleCopy: true)
    }

    func cancel() { task?.cancel() }

    func remove(chapter: Int?) async {
        activeRemovals += 1
        defer { activeRemovals -= 1 }
        if let task {
            task.cancel()
            await task.value
        }
        if let snapshot, let owner = await RetainedAudioOwner.resolve(snapshot),
           owner.bookID == book.id, owner.indexBase == 0 {
            if let chapter {
                await AudiobookDownloads.shared.removeDownload(snapshot: snapshot, chapterIndex: chapter)
            } else {
                await AudiobookDownloads.shared.clearDownloads(snapshot: snapshot)
            }
        }
        do {
            try await LocalAudioArtifactStore.shared.removeListenerDownload(bookID: book.id, chapterIndex: chapter)
            if let chapter {
                chapterStates.removeValue(forKey: chapter)
            } else {
                chapterStates = [:]
            }
            notifyProgress()
        } catch {
            report(error, context: "Remove download", title: L10n.string("settings.storageRemovalFailedTitle"))
        }
    }

    private func report(_ error: Error, context: String = "Chapter download",
                        title: String = L10n.string("player.downloadFailed")) {
        let message = AppErrorReporter.message(error, context: context)
        onError?(title, message)
        observers.removeAll { $0.owner == nil }
        for observer in observers where observer.owner != nil {
            observer.onError(title, message)
        }
    }
}
