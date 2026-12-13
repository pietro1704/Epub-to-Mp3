import Foundation

private struct RustConversionInvocation: @unchecked Sendable {
    let adapter: ConverterFFIAdapter
}

/// Local conversion entry point shared by the Apple clients.
///
/// This type deliberately has no transport or backend dependency. The Rust
/// FFI owns EPUB parsing, model selection, conversion, and artifact creation.
final class RustConversionCoordinator {
    private let adapter: ConverterFFIAdapter
    private let fileManager: FileManager
    private let outputStore: RustConversionOutputStore
    private let recoveryStore: BookConversionRecoveryStore

    typealias Executor = @MainActor (
        URL, String, Int32, Int32, ConversionOptions?,
        (@MainActor @Sendable (ConversionProgressEvent) -> Void)?,
        (@MainActor @Sendable (ChapterCompletionEvent) -> Void)?
    ) async throws -> Result

    typealias StreamingExecutor = @MainActor (
        URL, String, Int32, Int32, ConverterPlaybackControl, ConversionOptions?,
        (@MainActor @Sendable (ConversionProgressEvent) -> Void)?,
        (@MainActor @Sendable (ChapterCompletionEvent) -> Void)?,
        (@Sendable (Int, Int, Data) -> Bool)?
    ) async throws -> Result

    @MainActor
    static func execute(bookURL: URL, jobID: String, chapterStart: Int32, chapterEnd: Int32,
                        options: ConversionOptions? = nil,
                        onProgress: (@MainActor @Sendable (ConversionProgressEvent) -> Void)?,
                        onChapterCompleted: (@MainActor @Sendable (ChapterCompletionEvent) -> Void)?) async throws -> Result {
        try await RustConversionCoordinator().convert(bookURL: bookURL, jobID: jobID,
            chapterStart: chapterStart, chapterEnd: chapterEnd,
            options: options,
            onProgress: onProgress, onChapterCompleted: onChapterCompleted)
    }

    @MainActor
    static func makePlaybackControl() throws -> ConverterPlaybackControl {
        try ConverterFFIAdapter.shared.makePlaybackControl()
    }

    init(
        adapter: ConverterFFIAdapter = ConverterFFIAdapter.shared,
        fileManager: FileManager = .default,
        outputStore: RustConversionOutputStore = .shared,
        recoveryStore: BookConversionRecoveryStore? = nil
    ) {
        self.adapter = adapter
        self.fileManager = fileManager
        self.outputStore = outputStore
        self.recoveryStore = recoveryStore ?? (outputStore === RustConversionOutputStore.shared
            ? .shared : BookConversionRecoveryStore(root: outputStore.recoveryRoot))
    }

    func convert(
        bookURL: URL,
        jobID: String = UUID().uuidString,
        chapterStart: Int32 = -1,
        chapterEnd: Int32 = -1,
        options requestedOptions: ConversionOptions? = nil,
        playbackControl: ConverterPlaybackControl? = nil,
        onProgress: (@MainActor @Sendable (ConversionProgressEvent) -> Void)? = nil,
        onChapterCompleted: (@MainActor @Sendable (ChapterCompletionEvent) -> Void)? = nil,
        onAudioChunk: (@Sendable (Int, Int, Data) -> Bool)? = nil,
        readerChapterMap: ReaderConversionChapterMap? = nil,
        session openedSession: ConverterBookSession? = nil
    ) async throws -> Result {
        // Reject invalid explicit options before reading book bytes or prefs.
        if requestedOptions != nil {
            try adapter.validateConversionSupport(options: requestedOptions)
        }
        var options = requestedOptions
        let bookID = try await Task.detached { try SourceIdentityCache.shared.hash(of: bookURL) }.value
        options = try BookLanguageCorrections().applying(to: options ?? ConversionOptions(), bookID: bookID)
        options = options.map { BookPunctuation().applying(to: $0, bookID: bookID) }
        if options?.pronunciation == nil {
            let dictionary = BookPronunciationStore().load(bookID: bookID)
            if !dictionary.rules.isEmpty {
                var captured = options ?? ConversionOptions()
                captured.pronunciation = dictionary
                options = captured
            }
        }
        if options != nil {
            try adapter.validateConversionSupport(options: options)
        }
        #if canImport(Vision)
        // Before the first Rust open: image-only pages are narrated from this text.
        try await PdfOcrPreparer.vision(adapter: adapter)
            .prepare(bookURL, isCancelled: { playbackControl?.isCancellationRequested == true },
                     onPage: { page, total in
                         await onProgress?(.recognizing(jobID: jobID, page: page, total: total))
                     })
        #endif
        var bookSession = openedSession
        let requestedChapterPositions = try requestedChapterRange(
            session: &bookSession,
            in: bookURL,
            chapterStart: chapterStart,
            chapterEnd: chapterEnd,
            chapterPerFile: readerChapterMap != nil
        )
        #if os(iOS)
        if playbackControl != nil { try await TtsMissingVoicePreflight.validate(options: options) }
        #endif
        let parsedBook = bookSession
        let effectiveControl: ConverterPlaybackControl
        if let playbackControl {
            effectiveControl = playbackControl
        } else {
            effectiveControl = try await Self.makePlaybackControl()
        }
        let lease = try await outputStore.begin(bookURL: bookURL, jobID: jobID,
                                               cancel: { effectiveControl.cancel() })
        let outputDirectory = lease.outputDirectory
        let logURL = outputDirectory.appendingPathComponent("conversion.log")
        let recoveryStore = self.recoveryStore
        let recoveryBookID: String?
        do {
            recoveryBookID = playbackControl == nil && chapterStart < 0 && chapterEnd < 0
                ? try await recoveryStore.begin(bookURL: bookURL, jobID: jobID, options: options)
                : nil
        } catch {
            await outputStore.finish(lease)
            throw error
        }

        let events = ConversionEventDelivery()
        let activity = ConversionLiveActivitySession(jobID: jobID, isManualConversion: playbackControl == nil)
        // Leaving the app never cancels the job: see `ConversionBackgroundContinuation`.
        let backgroundContinuation = await ConversionBackgroundContinuation.shared
        await backgroundContinuation.jobStarted(
            jobID: jobID, title: bookURL.deletingPathExtension().lastPathComponent,
            origin: playbackControl == nil ? .manual : .readerStreaming)
        do {
            try Task.checkCancellation()
            await activity.start(title: bookURL.deletingPathExtension().lastPathComponent, bookID: lease.bookID)
            if let readerChapterMap {
                // Persist before Rust can publish artifacts, while this job
                // still owns its output lease. Interrupted jobs retain the axis.
                try JSONEncoder().encode(readerChapterMap).write(
                    to: outputDirectory.appendingPathComponent("reader-chapter-map.json"), options: .atomic
                )
            }
            try? appendLogLine("[Rust] conversion started: \(bookURL.lastPathComponent)", to: logURL)
            let manifest = try await withTaskCancellationHandler(operation: {
                try await withCheckedThrowingContinuation { continuation in
                    let invocation = RustConversionInvocation(adapter: self.adapter)
                    RustConversionWorkQueues.shared.enqueue(for: playbackControl == nil ? .manual : .listening) { [options] in
                        do {
                            guard !effectiveControl.isCancellationRequested else { throw CancellationError() }
                            let callbacks = ConversionCallbackBoundary(jobID: jobID, chapterMap: readerChapterMap,
                                cancelled: { effectiveControl.isCancellationRequested },
                                diagnostic: { line in try? self.appendLogLine(line, to: logURL) })
                            defer { callbacks.finish() }
                            let data = try invocation.adapter.convertBook(
                                at: bookURL,
                                outputDirectory: outputDirectory,
                                jobID: jobID,
                                chapterStart: chapterStart,
                                chapterEnd: chapterEnd,
                                options: options,
                                chapterPerFile: readerChapterMap != nil,
                                session: parsedBook,
                                playbackControl: effectiveControl,
                                onProgress: { data in
                                    guard let event = callbacks.progress(data) else {
                                        return
                                    }
                                    events.post {
                                        guard !effectiveControl.isCancellationRequested else { return }
                                        if let recoveryBookID {
                                            try? await recoveryStore.progress(
                                                bookID: recoveryBookID, jobID: jobID, total: event.chaptersTotal)
                                        }
                                        guard !effectiveControl.isCancellationRequested else { return }
                                        await activity.progress(event)
                                        backgroundContinuation.jobProgress(
                                            jobID: jobID, fraction: event.renderProgress?.fraction ?? event.percent / 100)
                                        guard !effectiveControl.isCancellationRequested else { return }
                                        onProgress?(event)
                                    }
                                },
                                onChapterCompleted: { data in
                                    guard let event = callbacks.chapter(data) else {
                                        return
                                    }
                                    events.post {
                                        guard !effectiveControl.isCancellationRequested else { return }
                                        if let recoveryBookID {
                                            try? await recoveryStore.progress(
                                                bookID: recoveryBookID, jobID: jobID, total: event.chaptersTotal,
                                                completed: event.chapterIndex)
                                        }
                                        guard !effectiveControl.isCancellationRequested else { return }
                                        await activity.chapter(event)
                                        guard !effectiveControl.isCancellationRequested else { return }
                                        onChapterCompleted?(event)
                                    }
                                },
                                onAudioChunk: onAudioChunk
                            )
                            continuation.resume(returning: data)
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            }, onCancel: {
                effectiveControl.cancel()
                Task { await activity.setPhase(.cancelling) }
            })
            // Callers must have seen every progress and chapter event once convert() returns.
            await events.drain()
            try Task.checkCancellation()
            let result = Result(jobID: jobID, manifestJSON: manifest, outputDirectory: outputDirectory)
            let finalSnapshot = try result.snapshot()
            if let requestedChapterPositions {
                try result.validateSelectedChapters(requestedChapterPositions,
                                                    requested: effectiveControl.requestedCoreChapters)
            }
            try? appendLogLine("[Rust] conversion finished", to: logURL)
            if let recoveryBookID {
                try await recoveryStore.finish(bookID: recoveryBookID, jobID: jobID, succeeded: true)
            }
            await activity.setPhase(.completed, total: finalSnapshot.chaptersTotal, completed: finalSnapshot.chaptersCompleted)
            await outputStore.finish(lease)
            await backgroundContinuation.jobFinished(jobID: jobID, success: true)
            return result
        } catch {
            await backgroundContinuation.jobFinished(jobID: jobID, success: false)
            await events.drain()
            await activity.setPhase(error is CancellationError || Task.isCancelled || effectiveControl.isCancellationRequested ? .cancelled : .failed)
            if let recoveryBookID {
                try? await recoveryStore.finish(bookID: recoveryBookID, jobID: jobID, succeeded: false)
            }
            try? appendLogLine("[Rust] conversion failed: \((error as? EmbeddedConverterError)?.diagnosticDescription ?? error.localizedDescription)", to: logURL)
            await outputStore.finish(lease)
            throw error
        }
    }

    func appendLogLine(_ line: String, to url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            fileManager.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((line + "\n").utf8))
    }

    /// The chapter count comes from the structure of the one session this start parses; the session is
    /// returned through `session` so the conversion reuses it instead of parsing the book again.
    private func requestedChapterRange(
        session: inout ConverterBookSession?,
        in bookURL: URL,
        chapterStart: Int32,
        chapterEnd: Int32,
        chapterPerFile: Bool
    ) throws -> ClosedRange<Int>? {
        do {
            try ConversionChapterSelection.validateBounds(start: chapterStart, end: chapterEnd)
        } catch {
            throw EmbeddedConverterError.conversionFailed("Invalid Rust chapter selection.")
        }
        if chapterStart == -1 && chapterEnd == -1 { return nil }
        let book = try session ?? adapter.openSession(at: bookURL, chapterPerFile: chapterPerFile)
        session = book
        let chapterCount: Int
        do {
            chapterCount = try book.chapterCount()
        } catch {
            throw EmbeddedConverterError.conversionFailed(
                "Rust chapter metadata is missing or invalid."
            )
        }
        do {
            return try ConversionChapterSelection.resolve(start: chapterStart, end: chapterEnd,
                                                          chapterCount: chapterCount)
        } catch {
            throw EmbeddedConverterError.conversionFailed(
                "The selected Rust chapter range exceeds the EPUB chapter count."
            )
        }
    }
}
