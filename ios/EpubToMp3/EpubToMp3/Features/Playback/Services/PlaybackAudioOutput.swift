import Combine
import Foundation

/// Confirmed advancing media time, scoped to the current item. Intent to play
/// never creates a sample. A watchdog clears stale output even if ticks stop.
@MainActor
final class PlaybackAudioOutput: ObservableObject {
    struct Position: Equatable {
        var chapterIndex: Int
        let seconds: TimeInterval
        let duration: TimeInterval
        let sentenceID: String?
        let itemSeconds: TimeInterval
        let itemDuration: TimeInterval
        var alignment: SpeechAudioAlignment? = nil
        var bookID: String? = nil
    }
    @Published private(set) var position: Position?
    private var previous: (item: ObjectIdentifier, seconds: TimeInterval)?
    /// True while a new item is playing and nothing of it has been confirmed as heard.
    private(set) var isBetweenItems = false
    private var expiry: Task<Void, Never>?
    private var confirmed: (item: ObjectIdentifier, position: Position)?

    private var readerJob: (jobID: String, bookID: String)?
    private var mountedJobID: String?

    /// Ownership records of manual conversions, whose audio may count chapters as the converter does.
    var rustOutputs = RustConversionOutputStore.shared
    /// The map from the converter's chapters to the reader's for a book, nil when none can be trusted.
    var converterChapterMap: (_ bookID: String) async -> ReaderConversionChapterMap? = { _ in nil }
    /// Advances when a chapter map arrives, so a reader that waited for it can follow.
    @Published private(set) var chapterMapRevision = 0
    private var axis: (jobID: String, isConverter: Bool, map: ReaderConversionChapterMap?)?
    private var mapLoad: Task<Void, Never>?

    /// The one translation from the chapter the audio counts (zero-based) to the reader's chapter, for
    /// "Go to reading", following and highlighting. Nil while a converter-numbered job has no map.
    func readerChapter(_ chapter: Int, jobID: String?) -> Int? {
        guard let jobID, let axis = chapterAxis(of: jobID), axis.isConverter else { return chapter }
        return axis.map.flatMap { try? $0.readerPosition(for: chapter) }
    }

    /// False only for converter-numbered audio whose map is missing: the reader cannot be moved to it.
    func hasReaderChapters(jobID: String?) -> Bool {
        guard let jobID, let axis = chapterAxis(of: jobID), axis.isConverter else { return true }
        return axis.map != nil
    }

    /// True when converter-numbered audio can be translated.
    func translatesChapters(ofConverterJob jobID: String) -> Bool { chapterAxis(of: jobID)?.map != nil }

    /// Nil for audio bound to its reader, which already counts chapters as the reader does.
    private func chapterAxis(of jobID: String)
        -> (jobID: String, isConverter: Bool, map: ReaderConversionChapterMap?)? {
        guard bookID(for: jobID) == nil else { return nil }
        if let axis, axis.jobID == jobID { return axis }
        mapLoad?.cancel()
        guard case .converterAxis(let book) = ReaderAudioOwnership(jobID: jobID, rustOutputs: rustOutputs) else {
            axis = (jobID, false, nil)
            return axis
        }
        axis = (jobID, true, nil)
        mapLoad = Task { [weak self, converterChapterMap] in
            let map = await converterChapterMap(book)
            guard !Task.isCancelled, let self, self.axis?.jobID == jobID, let map else { return }
            self.axis?.map = map
            self.chapterMapRevision += 1
        }
        return axis
    }

    func bindReaderJob(_ jobID: String, to bookID: String) {
        readerJob = (jobID, bookID)
    }

    func didMountQueue(for jobID: String?) {
        clear()
        confirmed = nil
        mountedJobID = jobID
        // Records can appear and a load can fail: a new queue asks again, and before any tap needs it.
        if axis?.map == nil { axis = nil }
        if let jobID { _ = chapterAxis(of: jobID) }
    }

    func snapshotChanged(to jobID: String?) {
        // A different projection can reuse the live queue. Until the queue is
        // mounted again its items cannot safely be attributed to the new job.
        if mountedJobID != jobID {
            mountedJobID = nil
            confirmed = nil
            clear()
        }
    }

    func bookID(for jobID: String?) -> String? {
        guard let jobID else { return nil }
        let prefix = "embedded-"
        if jobID.hasPrefix(prefix) {
            let id = jobID.dropFirst(prefix.count)
            return id.isEmpty ? nil : String(id)
        }
        return readerJob?.jobID == jobID ? readerJob?.bookID : nil
    }

    /// `isReady` is false while the item's own timing is still being read.
    func sample(item: ObjectIdentifier?, seconds: TimeInterval, isOutputting: Bool, position: Position,
                isReady: Bool = true) {
        guard let item, seconds.isFinite, isOutputting else { clear(); return }
        let advanced = previous.map { $0.item == item && seconds > $0.seconds } ?? false
        if previous?.item != item { isBetweenItems = true }
        previous = (item, seconds)
        guard advanced, isReady else {
            if !isReady { isBetweenItems = true }
            expire()
            return
        }
        isBetweenItems = false
        guard let chapter = readerChapter(position.chapterIndex, jobID: mountedJobID) else { expire(); return }
        var sampled = position
        sampled.chapterIndex = chapter
        sampled.bookID = bookID(for: mountedJobID)
        self.position = sampled
        confirmed = (item, sampled)
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 800_000_000) } catch { return }
            self?.clear()
        }
    }

    /// The last confirmed position, valid only while that item still rests where it was confirmed.
    /// For navigation while paused; it is never published as audible output.
    func restingPosition(item: ObjectIdentifier?, seconds: TimeInterval) -> Position? {
        guard let confirmed, confirmed.item == item, abs(seconds - confirmed.position.itemSeconds) <= 0.5
        else { return nil }
        return confirmed.position
    }

    func clear() {
        previous = nil
        isBetweenItems = false
        expire()
    }

    private func expire() {
        expiry?.cancel()
        expiry = nil
        if position != nil { position = nil }
    }
}
