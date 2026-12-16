import Foundation

// Reader source-coordinate projection stays outside the Foundation conversion facade.
extension RustConversionCoordinator {
    @MainActor
    static func executeStreaming(
        bookURL: URL,
        jobID: String,
        chapterStart: Int32,
        chapterEnd: Int32,
        control: ConverterPlaybackControl,
        options: ConversionOptions? = nil,
        onProgress: (@MainActor @Sendable (ConversionProgressEvent) -> Void)?,
        onChapterCompleted: (@MainActor @Sendable (ChapterCompletionEvent) -> Void)?,
        onAudioChunk: (@Sendable (Int, Int, Data) -> Bool)?
    ) async throws -> Result {
        let coordinator = RustConversionCoordinator()
        // Manual conversion uses the Rust structure directly; streaming is
        // requested by a reader/book surface and uses its persisted chapter axis.
        guard bookURL.pathExtension.lowercased() == "epub", chapterStart >= 0 else {
            return try await coordinator.convert(
                bookURL: bookURL, jobID: jobID, chapterStart: chapterStart, chapterEnd: chapterEnd,
                options: options, playbackControl: control, onProgress: onProgress,
                onChapterCompleted: onChapterCompleted, onAudioChunk: onAudioChunk
            )
        }
        // One session per listening start: its structure builds the chapter map and the conversion reuses it.
        let (chapterMap, book) = try await Task.detached(priority: .userInitiated) {
            try openListeningSession(bookURL: bookURL)
        }.value
        try Task.checkCancellation()
        // An open-ended request is listening from here on, so a page without text starts at the next one.
        // A bounded request names specific chapters and keeps failing.
        if chapterEnd < 0, let redirect = chapterMap.listeningRedirect(from: Int(chapterStart)) { throw redirect }
        let coreStart = try chapterMap.corePosition(for: Int(chapterStart))
        let coreEnd = chapterEnd < 0 ? -1 : try chapterMap.corePosition(for: Int(chapterEnd))
        control.installReaderChapterMap(chapterMap)
        let projectedAudio: (@Sendable (Int, Int, Data) -> Bool)?
        if let callback = onAudioChunk {
            projectedAudio = { coreIndex, chunkIndex, data in
                guard let readerIndex = try? chapterMap.readerPosition(for: coreIndex) else { return false }
                return callback(readerIndex, chunkIndex, data)
            }
        } else { projectedAudio = nil }
        let result = try await coordinator.convert(
            bookURL: bookURL,
            jobID: jobID,
            chapterStart: Int32(coreStart),
            chapterEnd: Int32(coreEnd),
            options: options,
            playbackControl: control,
            onProgress: { event in onProgress?(event) },
            onChapterCompleted: { event in onChapterCompleted?(event) },
            onAudioChunk: projectedAudio,
            readerChapterMap: chapterMap,
            session: book
        )
        let projected = try chapterMap.manifest(result.manifestJSON)
        return Result(jobID: result.jobID, manifestJSON: projected, outputDirectory: result.outputDirectory)
    }

    /// Opens the book once for a listening start and reads its chapter map from that session.
    nonisolated static func openListeningSession(bookURL: URL) throws
        -> (map: ReaderConversionChapterMap, session: ConverterBookSession) {
        let session = try ConverterFFIAdapter.shared.openSession(at: bookURL, chapterPerFile: true)
        return (try listeningChapterMap(bookURL: bookURL, session: session), session)
    }

    /// The map for a conversion made without the reader, or nil unless that structure is the
    /// same chapter list listening uses (same source documents and text, in the same order).
    nonisolated static func converterChapterMap(bookURL: URL) -> ReaderConversionChapterMap? {
        struct Structure: Decodable, Equatable {
            struct Chapter: Decodable, Equatable { let sourcePath: String; let textChars: Int? }
            let chapters: [Chapter]
        }
        func structure(_ session: ConverterBookSession) -> Structure? {
            (try? session.structureJSON()).flatMap { try? JSONDecoder().decode(Structure.self, from: $0) }
        }
        guard bookURL.pathExtension.lowercased() == "epub",
              let converter = try? ConverterFFIAdapter.shared.openSession(at: bookURL, chapterPerFile: false),
              let listening = try? ConverterFFIAdapter.shared.openSession(at: bookURL, chapterPerFile: true),
              let converted = structure(converter), converted == structure(listening) else { return nil }
        return try? listeningChapterMap(bookURL: bookURL, session: listening)
    }

    /// The map listening uses between the reader's chapters and the Rust conversion chapters.
    nonisolated static func listeningChapterMap(bookURL: URL) throws -> ReaderConversionChapterMap {
        try listeningChapterMap(bookURL: bookURL,
                                session: ConverterFFIAdapter.shared.openSession(at: bookURL, chapterPerFile: true))
    }

    nonisolated static func listeningChapterMap(bookURL: URL, session: ConverterBookSession) throws
        -> ReaderConversionChapterMap {
        let bookID = try SourceIdentityCache.shared.hash(of: bookURL)
        let reader = LocalFulltextCache.read(bookId: bookID)
            ?? EpubFallbackParser.parse(url: bookURL, bookId: bookID)
        return try ReaderConversionChapterMap(reader: reader, metadata: session.structureJSON())
    }
}

extension LibraryStore {
    /// `converterChapterMap` for a library book; nil when its file cannot be opened or trusted.
    func converterChapterMap(bookID: String) async -> ReaderConversionChapterMap? {
        guard let file = try? await openBookFileAsync(id: bookID, markingRead: false) else { return nil }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        return await Task.detached { RustConversionCoordinator.converterChapterMap(bookURL: file) }.value
    }
}
