import AVFoundation
import Foundation

/// Owns bounded sentence timing and resolves a reader anchor into one playback
/// command. Snapshot loading must finish before a proportional seek is applied.
@MainActor
final class ReaderPlaybackSeek {
    enum Anchor { case sentence(TimeInterval), ratio(Double), beginning }
    enum Plan {
        case resume
        case pending(PendingPlaybackSeek.ChapterRequest, waitingForFirstAudio: Bool)
        case chapter(Int, Anchor)
    }
    /// Per-chapter sentence-id → audio-ms timing maps, injected through
    /// `AudioPlayer.setSentenceTiming`. Lookup is cheap and only used by `startFromReaderPage`
    /// when a precise sentence-anchored seek is preferred over the
    /// char-uniform ratio approximation. Capped at the most-recent ~8
    /// chapters to keep memory bounded.

    private var sentenceTimingByChapter: [Int: [String: Int]] = [:]
    private var sentenceTimingOrder: [Int] = []
    private static let sentenceTimingCacheSize = 8
    func timingMap(for chapter: Int) -> [String: Int]? { sentenceTimingByChapter[chapter] }
    /// Inject a sentence-id → start-ms map for `chapterIndex` (which
    /// is a playable-chapter index, same space as `currentChapterIndex`).
    /// Idempotent; pass an empty dictionary to clear.
    func setTiming(_ map: [String: Int], forChapterIndex chapterIndex: Int) {
        if map.isEmpty {
            sentenceTimingByChapter.removeValue(forKey: chapterIndex)
            sentenceTimingOrder.removeAll { $0 == chapterIndex }
            return
        }
        sentenceTimingByChapter[chapterIndex] = map
        sentenceTimingOrder.removeAll { $0 == chapterIndex }
        sentenceTimingOrder.append(chapterIndex)
        while sentenceTimingOrder.count > Self.sentenceTimingCacheSize {
            let evict = sentenceTimingOrder.removeFirst()
            sentenceTimingByChapter.removeValue(forKey: evict)
        }
    }
    /// Seconds into the finished chapter file of `snapshot` where `ratio` of the chapter starts, when
    /// that file covers the place. Coverage and the audio time are converter-core's `seekMs`; nil keeps
    /// the caller's behavior (a new synthesis, or the proportional seek).
    /// Nothing synthesizes while a finished file plays, so the queue must already hold what follows.
    private static func laterChaptersAreReady(after index: Int, snapshot: JobSnapshot, bookID: String) -> Bool {
        let ready = Set(snapshot.playableChapters
            .filter { $0.isCompleted && ($0.textOffset ?? 0) == 0 }.map(\.index))
        return LocalFulltextCache.read(bookId: bookID)?.chapters
            .filter { $0.zeroBasedEpubIndex > index && $0.text.contains { !$0.isWhitespace } }
            .allSatisfy { ready.contains($0.zeroBasedEpubIndex) } ?? false
    }

    static func preparedSeconds(chapter readerChapterIndex: Int, ratio: Double,
                                snapshot: JobSnapshot, bookID: String) -> TimeInterval? {
        guard laterChaptersAreReady(after: readerChapterIndex, snapshot: snapshot, bookID: bookID) else { return nil }
        return seconds(chapter: readerChapterIndex, ratio: ratio, snapshot: snapshot, bookID: bookID)
    }

    /// `preparedSeconds` for a caller that synthesizes the following chapters itself.
    static func seconds(chapter readerChapterIndex: Int, ratio: Double,
                        snapshot: JobSnapshot, bookID: String) -> TimeInterval? {
        guard ratio.isFinite, (0...1).contains(ratio), snapshot.chapterIndexBase != 1,
              let chapter = snapshot.playableChapters.first(where: { $0.index == readerChapterIndex }),
              chapter.isCompleted, let path = chapter.downloadUrl,
              let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path), file.isFileURL,
              let source = LocalFulltextCache.read(bookId: bookID)?.chapters
                  .first(where: { $0.zeroBasedEpubIndex == readerChapterIndex }),
              let duration = chapter.durationSeconds ?? (try? AVAudioFile(forReading: file))
                  .map({ Double($0.length) / $0.fileFormat.sampleRate }), duration > 0,
              let seekMs = SyncEngine.timing(chapterIndex: source.index, text: source.text,
                  durationSeconds: duration, textOffset: chapter.textOffset ?? 0,
                  seekTextOffset: ConverterPlaybackControl.textOffset(
                      ratio: ratio, chars: source.text.unicodeScalars.count))?.seekMs
        else { return nil }
        return Double(seekMs) / 1000
    }

    func plan(chapter readerChapterIndex: Int, sentenceID: String?, ratio: Double?, wordRatio: Double?,
              seconds: TimeInterval? = nil, snapshot: JobSnapshot?, hasPlayer: Bool, segmentMode: Bool,
              segments: PlaybackSegmentSession, navigation: ChapterNavigationDecision) -> Plan {
        guard let snapshot else { return .resume }
        if !hasPlayer, snapshot.playableChapters.isEmpty, !snapshot.isTerminal {
            let ratio = ratio.flatMap { $0.isFinite ? max(0, min(1, $0)) : nil }
            return .pending(.init(id: UUID(), jobID: snapshot.jobId, chapterIndex: readerChapterIndex,
                                  autoplay: true, readerPageRatio: ratio,
                                  navigationTarget: .readerPage(ratio ?? 0)), waitingForFirstAudio: true)
        }
        if segmentMode, hasPlayer {
            let duration = segments.confirmedEnd(for: readerChapterIndex, snapshot: snapshot)
                ?? segments.estimatedDurations[readerChapterIndex] ?? 0
            let ratio = max(0, min(1, ratio ?? 0))
            let position = seconds ?? sentencePosition(sentenceID, chapter: readerChapterIndex, wordRatio: wordRatio)
            return .pending(.init(id: UUID(), jobID: snapshot.jobId, chapterIndex: readerChapterIndex,
                                  autoplay: true, position: position ?? ratio * duration,
                                  readerPageRatio: position == nil && ratio > 0 && duration <= 0 ? ratio : nil,
                                  navigationTarget: position.map { .chapterTime($0) } ?? .readerPage(ratio)),
                            waitingForFirstAudio: false)
        }
        // Reader space is EPUB-zero-based. A nonnarratable preface selects the
        // first playable chapter rather than silently producing no audio.
        let target = navigation.playableIndex(forEpubZeroBased: readerChapterIndex, in: snapshot) ?? 0
        if let position = seconds ?? sentencePosition(sentenceID, chapter: target, wordRatio: wordRatio) {
            return .chapter(target, .sentence(position))
        }
        if let ratio, ratio > 0 { return .chapter(target, .ratio(ratio)) }
        return .chapter(target, .beginning)
    }

    private func sentencePosition(_ sentenceID: String?, chapter: Int, wordRatio: Double?) -> TimeInterval? {
        guard let sentenceID, let map = sentenceTimingByChapter[chapter], let start = map[sentenceID] else { return nil }
        return Self.sentenceStartMs(startMs: start, nextStartMs: map.values.filter { $0 > start }.min(),
                                    offsetRatio: wordRatio ?? 0) / 1000
    }
    nonisolated static func sentenceStartMs(
        startMs: Int,
        nextStartMs: Int?,
        offsetRatio: Double
    ) -> Double {
        let ratio = min(1, max(0, offsetRatio.isFinite ? offsetRatio : 0))
        let endMs = max(startMs, nextStartMs ?? startMs)
        return Double(startMs) + Double(endMs - startMs) * ratio
    }
}

extension JobSnapshot {
    /// Whether every voice this job spoke with is still one `preferences` asks for. The secondary voice
    /// counts, so audio the system fallback produced is kept. A job that names no engine is not trusted.
    func isNarrated(accordingTo preferences: TtsPreferences) -> Bool {
        func used(_ value: String?) -> [String] {
            value?.components(separatedBy: " + ").filter { !$0.isEmpty } ?? []
        }
        let accepted = [preferences.primary] + [preferences.secondary].compactMap { $0 }
            + Array((preferences.languageVoices ?? [:]).values)
        let engines = used(engine)
        let names = Set(accepted.compactMap { $0.modelID ?? $0.voice })
        // A selection without a model or voice follows the engine's own default.
        let openEngine = accepted.contains { $0.modelID == nil && $0.voice == nil && engines.contains($0.engine) }
        return !engines.isEmpty && engines.allSatisfy { engine in accepted.contains { $0.engine == engine } }
            && (openEngine || used(voice).allSatisfy(names.contains))
    }
}
