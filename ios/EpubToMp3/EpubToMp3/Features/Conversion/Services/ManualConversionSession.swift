import Combine
import Foundation

@MainActor
final class ManualConversionSession: ObservableObject {
    enum Phase: Equatable {
        case idle, preparing, converting, cancelling, completed, cancelled, failed
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: RustConversionCoordinator.ConversionProgressEvent?
    @Published private(set) var result: RustConversionCoordinator.Result?
    @Published private(set) var errorMessage: String?
    /// PDF pages without selectable text, which the core leaves out of narration.
    @Published private(set) var skippedPages = 0
    /// Last progress event that named a provider; later events without one do not erase it.
    @Published private(set) var activeVoice: RustConversionCoordinator.ConversionProgressEvent?
    /// The chapters of the current run as Rust reads them; ready ones play while it converts.
    @Published private(set) var chapterProgress: ConversionChapterProgress?
    private var runChapters: [ConversionChapterProgress.Source] = []
    private var chapterEvents: [ConversionChapterProgress.Event] = []
    private var readyChapters: [Int: RustConversionCoordinator.ChapterCompletionEvent] = [:]
    private(set) var failure: Error?
    private(set) var requestID = UUID()

    private let executor: RustConversionCoordinator.Executor
    private var task: Task<RustConversionCoordinator.Result, Error>?
    private(set) var activeJobID: String?

    init(executor: @escaping RustConversionCoordinator.Executor = RustConversionCoordinator.execute) {
        self.executor = executor
    }

    var isRunning: Bool {
        phase == .preparing || phase == .converting || phase == .cancelling
    }

    func reportValidationFailure(_ message: String) {
        guard !isRunning else { return }
        skippedPages = 0
        activeVoice = nil
        requestID = UUID()
        failure = nil
        result = nil
        progress = nil
        errorMessage = message
        resetChapters([])
        phase = .failed
    }

    func run(file: URL, start: Int32, end: Int32, options: ConversionOptions?,
             chapters: [ConversionChapterOption] = []) async {
        guard !isRunning else { return }
        let jobID = UUID().uuidString
        activeJobID = jobID
        requestID = UUID()
        failure = nil
        result = nil
        progress = nil
        errorMessage = nil
        skippedPages = 0
        activeVoice = nil
        resetChapters(chapters.filter {
            (start < 0 || $0.position >= Int(start)) && (end < 0 || $0.position <= Int(end))
        }.map { .init(index: $0.position, title: $0.label) })
        phase = .preparing
        refreshChapters()
        let executor = self.executor
        let pending = Task { @MainActor [weak self] in
            try Task.checkCancellation()
            if file.pathExtension.lowercased() == "pdf" {
                let skipped = await Task.detached(priority: .userInitiated) { Self.skippedPageCount(in: file) }.value
                try Task.checkCancellation()
                if self?.activeJobID == jobID { self?.skippedPages = skipped }
            }
            let output = try await executor(file, jobID, start, end, options, { [weak self] event in
                self?.receive(event, jobID: jobID)
            }, { [weak self] chapter in
                self?.receive(chapter, jobID: jobID)
            })
            try Task.checkCancellation()
            return output
        }
        task = pending
        defer {
            if activeJobID == jobID {
                task = nil
                activeJobID = nil
            }
        }
        do {
            let output = try await withTaskCancellationHandler(operation: {
                try await pending.value
            }, onCancel: { pending.cancel() })
            guard activeJobID == jobID else { return }
            try Task.checkCancellation()
            guard !pending.isCancelled, phase != .cancelling else { throw CancellationError() }
            guard output.jobID == jobID else {
                throw EmbeddedConverterError.conversionFailed("Conversion returned a different manual job.")
            }
            result = output
            phase = .completed
            refreshChapters()
        } catch {
            guard activeJobID == jobID else { return }
            if pending.isCancelled || error is CancellationError {
                phase = .cancelled
            } else {
                failure = error
                errorMessage = AppErrorReporter.message(error, context: "Manual conversion")
                phase = .failed
            }
            refreshChapters()
        }
    }

    /// The ready chapters of this run as a playable queue, positioned on `chapterIndex`.
    func playback(startingAt chapterIndex: Int) -> (snapshot: JobSnapshot, position: Int)? {
        guard let snapshot = readySnapshot(),
              let position = snapshot.playableChapters.firstIndex(where: { $0.index == chapterIndex }) else { return nil }
        return (snapshot, position)
    }

    /// Every ready chapter, so a player already on this run can pick up the ones that arrived since.
    func readySnapshot() -> JobSnapshot? {
        let ready = (chapterProgress?.chapters ?? []).filter(\.playable).compactMap { readyChapters[$0.index] }
        return ready.last?.snapshot(chapters: ready.map(\.playableChapter))
    }

    /// A player already on this run adopts chapters that finish while it plays.
    func offerReadyChapters(to player: AudioPlayer) {
        guard isRunning, let snapshot = readySnapshot(), let current = player.snapshot,
              current.jobId == snapshot.jobId,
              current.playableChapters.count < snapshot.playableChapters.count else { return }
        player.updateSnapshot(snapshot)
    }

    private func resetChapters(_ chapters: [ConversionChapterProgress.Source]) {
        runChapters = chapters
        chapterEvents = []
        readyChapters = [:]
        chapterProgress = nil
    }

    private func refreshChapters() {
        guard !runChapters.isEmpty else { return }
        let status: String
        switch phase {
        case .completed: status = "completed"
        case .failed: status = "failed"
        case .cancelled: status = "cancelled"
        case .idle, .preparing, .converting, .cancelling: status = "running"
        }
        do {
            chapterProgress = try ConversionChapterProgress.read(status: status, chapters: runChapters,
                                                                 events: chapterEvents)
        } catch {
            _ = AppErrorReporter.message(error, context: "Manual conversion chapter progress")
        }
    }

    /// An unreadable book reports its own error through the conversion itself.
    private nonisolated static func skippedPageCount(in file: URL) -> Int {
        guard let data = try? ConverterFFIAdapter.shared.openBook(at: file).metadataJSON,
              let metadata = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return 0 }
        return metadata["skipped_pages"] as? Int ?? 0
    }

    func cancel() {
        guard isRunning, phase != .cancelling else { return }
        phase = .cancelling
        task?.cancel()
    }

    private func receive(_ event: RustConversionCoordinator.ConversionProgressEvent, jobID: String) {
        guard activeJobID == jobID, event.jobId == jobID, isRunning,
              phase != .cancelling, task?.isCancelled != true else { return }
        progress = event
        if event.engine != nil { activeVoice = event }
        phase = .converting
        if let index = event.chapterIndex, !chapterEvents.contains(where: { $0.index == index }) {
            chapterEvents.append(.init(kind: "started", index: index))
            refreshChapters()
        }
    }

    private func receive(_ chapter: RustConversionCoordinator.ChapterCompletionEvent, jobID: String) {
        guard activeJobID == jobID, chapter.jobId == jobID, isRunning,
              phase != .cancelling, task?.isCancelled != true else { return }
        readyChapters[chapter.chapterIndex] = chapter
        chapterEvents.append(.init(kind: "completed", index: chapter.chapterIndex, audioPath: chapter.audioPath.path))
        phase = .converting
        refreshChapters()
    }
}

/// `converter_core::conversion_chapter_progress`: Rust folds the run's events; Swift only renders it.
struct ConversionChapterProgress: Decodable, Equatable {
    struct Source: Encodable {
        let index: Int
        let title: String
    }

    struct Event: Encodable {
        let kind: String
        let index: Int
        var audioPath: String? = nil
    }

    struct Chapter: Decodable, Equatable {
        let index: Int
        let title: String
        let state: String?
        let playable: Bool

        var stateLabel: String? {
            switch state {
            case "ready": return L10n.string("convert.completed")
            case "converting": return L10n.string("toc.audioPreparing")
            case "failed": return L10n.string("convert.failed")
            default: return nil
            }
        }
    }

    let chapters: [Chapter]
    let ready: Int
    let total: Int
    let converting: Bool

    static func read(status: String, chapters: [Source], events: [Event]) throws -> Self {
        struct Request: Encodable {
            let status: String
            let chapters: [Source]
            let events: [Event]
        }
        let request = try JSONEncoder().encode(Request(status: status, chapters: chapters, events: events))
        return try JSONDecoder().decode(Self.self,
            from: ConverterFFIAdapter.shared.conversionChapterProgressJSON(request: request))
    }
}
