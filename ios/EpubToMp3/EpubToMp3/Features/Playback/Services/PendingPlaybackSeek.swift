import Foundation
import AVFoundation

/// Owns pending seek identity, requested autoplay, and asynchronous duration
/// resolution. Queue mutations are emitted to AudioPlayer only after identity
/// is rechecked; stale duration completions cannot commit another request.
@MainActor
final class PendingPlaybackSeek {
    struct ChapterRequest {
        let id: UUID
        let jobID: String
        var chapterIndex: Int
        var autoplay: Bool
        var position: TimeInterval = 0
        var readerPageRatio: Double? = nil
        var allowsFinalEndpoint = false
        var isApplying = false
        var approximateRatio: Double? = nil
        var startsAtGeneratedOrigin = false
        var navigationTarget: PlaybackNavigationTarget? = nil
        var relativeSkip = false
        /// Set while the target lies beyond the audio the job has produced so far; a play tap abandons such a wait.
        var isWaitingForAudio = false
    }

    struct ProportionalRequest {
        let ratio: Double
        let jobID: String
        let forChapterIndex: Int
    }

    var activeID: UUID?
    var autoplay: Bool?
    var proportional: ProportionalRequest?
    var chapter: ChapterRequest? {
        didSet {
            navigationChanged(chapter.map {
                .init(requestID: $0.id, jobID: $0.jobID, chapterIndex: $0.chapterIndex,
                      target: $0.navigationTarget ?? .chapterTime($0.position))
            })
        }
    }
    private var durationTask: Task<Void, Never>?
    private var measuredSkipDurations: [Int: TimeInterval] = [:]
    private let navigationChanged: (PendingNavigation?) -> Void
    init(navigationChanged: @escaping (PendingNavigation?) -> Void) {
        self.navigationChanged = navigationChanged
    }
    func cancel() {
        durationTask?.cancel()
        durationTask = nil
        measuredSkipDurations.removeAll()
        chapter = nil
        activeID = nil
        autoplay = nil
    }
    /// Promote only after retained audio has been measured and found unavailable.
    func requestApproximateStart() -> Bool {
        guard var request = chapter, let ratio = request.approximateRatio else { return false }
        request.isApplying = false
        request.navigationTarget = .approximateTime(ratio)
        chapter = request
        return true
    }

    func resolve(snapshot currentSnapshot: @escaping () -> JobSnapshot?,
                 hasPlayer: Bool, isSegmentMode: Bool, segments: PlaybackSegmentSession,
                 resolveURL: @escaping (String?, String, Int) -> URL?,
                 selectChapters: ([JobSnapshot.Chapter]) -> Void,
                 retry: @escaping () -> Void, cancel: @escaping () -> Void,
                 waiting: @escaping () -> Void,
                 rebuild: @escaping (ChapterRequest, [(URL, SegmentBacklog.Identity?)], TimeInterval, TimeInterval) -> Void) {
        guard var pending = chapter, !pending.isApplying,
              let snapshot = currentSnapshot(), snapshot.jobId == pending.jobID, hasPlayer else { return }
        if pending.relativeSkip {
            guard let target = resolveRelativeSkip(pending, snapshot: snapshot, segments: segments,
                isSegmentMode: isSegmentMode, resolveURL: resolveURL, retry: retry, cancel: cancel) else { return }
            pending = target
            if chapter?.chapterIndex != target.chapterIndex || chapter?.position != target.position {
                chapter = target
            }
        }
        if case .approximateTime = pending.navigationTarget, !pending.startsAtGeneratedOrigin { return }
        if let ratio = pending.readerPageRatio {
            if isSegmentMode {
                guard let duration = segments.confirmedEnd(for: pending.chapterIndex, snapshot: currentSnapshot())
                    ?? segments.estimatedDurations[pending.chapterIndex], duration > 0 else { return }
                pending.position = ratio * duration
                pending.readerPageRatio = nil
                self.chapter = pending
            } else {
                guard let chapter = snapshot.playableChapters.first(where: { $0.index == pending.chapterIndex }),
                      let url = resolveURL(chapter.downloadUrl,
                          snapshot.jobId, chapter.index) else { return }
                pending.isApplying = true
                self.chapter = pending
                durationTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    let time = try? await AVURLAsset(url: url).load(.duration)
                    guard !Task.isCancelled, var current = self.chapter,
                          current.id == pending.id else { return }
                    guard let time,
                          let duration = PlaybackSegmentSession.validatedDurationSeconds(time.seconds, isReadyToPlay: true) else {
                        cancel()
                        return
                    }
                    current.position = ratio * duration
                    current.readerPageRatio = nil
                    current.isApplying = false
                    self.chapter = current
                    retry()
                }
                return
            }
        }
        let entries: [(URL, SegmentBacklog.Identity?)]
        if isSegmentMode {
            let retained = segments.files.filter { $0.key.chapterIndex >= pending.chapterIndex }
                .sorted { $0.key < $1.key }
            guard retained.first?.key.chapterIndex == pending.chapterIndex else {
                waiting()
                return
            }
            if pending.startsAtGeneratedOrigin {
                guard retained.first?.key.segmentIndex == 0 else { waiting(); return }
                pending.position = segments.startingPosition(for: pending.chapterIndex)
                self.chapter = pending
                rebuild(pending, retained.map { ($0.value, Optional($0.key)) }, 0, pending.position)
                return
            }
            if pending.position < segments.startingPosition(for: pending.chapterIndex),
               requestApproximateStart() { return }
            if pending.position > 0 {
                pending.isApplying = true
                self.chapter = pending
                // Load real durations without blocking the main actor. Request
                // identity fences every await against replacement or teardown.
                durationTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    var durations: [TimeInterval] = []
                    let origin = segments.startingPosition(for: pending.chapterIndex)
                    var total = origin
                    for (identity, url) in retained where identity.chapterIndex == pending.chapterIndex {
                        guard !Task.isCancelled, self.chapter?.id == pending.id else { return }
                        // Missing ordinal durations cannot be treated as zero.
                        // A sparse prefix waits for its gap or full-file handoff.
                        guard identity.segmentIndex == durations.count else { break }
                        let duration: TimeInterval
                        if let cached = segments.durations[identity] {
                            duration = cached
                        } else {
                            do {
                                let time = try await AVURLAsset(url: url).load(.duration)
                                guard !Task.isCancelled, self.chapter?.id == pending.id else { return }
                                guard let value = PlaybackSegmentSession.validatedDurationSeconds(time.seconds, isReadyToPlay: true) else {
                                    cancel()
                                    return
                                }
                                duration = value
                                segments.recordDuration(value, identity: identity)
                            } catch {
                                guard self.chapter?.id == pending.id else { return }
                                cancel()
                                return
                            }
                        }
                        durations.append(duration)
                        total += duration
                        if total > pending.position { break }
                    }
                    guard !Task.isCancelled, var resolved = self.chapter,
                          resolved.id == pending.id else { return }
                    // Confirmation may arrive while duration loading is suspended.
                    // Reconcile the existing request, preserving its identity and intent.
                    if let end = segments.confirmedEnd(for: resolved.chapterIndex, snapshot: currentSnapshot()),
                       resolved.position >= end {
                        if resolved.relativeSkip, !resolved.allowsFinalEndpoint {
                            resolved.isApplying = false
                            self.chapter = resolved
                            self.durationTask = nil
                            retry()
                            return
                        }
                        resolved.position = end
                        resolved.allowsFinalEndpoint = true
                        self.chapter = resolved
                    }
                    // Do not silently clamp a target whose segment has not
                    // arrived yet. Enqueue retries this pending request.
                    guard let resolution = StreamedChapterSeek.resolve(position: resolved.position,
                        startingPosition: origin, durations: durations,
                        allowsFinalEndpoint: resolved.allowsFinalEndpoint) else {
                        cancel()
                        return
                    }
                    switch resolution {
                    case .waiting:
                        self.chapter?.isApplying = false
                        self.chapter?.isWaitingForAudio = true
                        self.durationTask = nil
                        // Retain files, but release paused queue capacity so Rust
                        // can produce the segment containing the requested time.
                        waiting()
                        if segments.files.keys.filter({ $0.chapterIndex == pending.chapterIndex }).count
                            > retained.filter({ $0.key.chapterIndex == pending.chapterIndex }).count {
                            retry()
                        }
                        return
                    case .ready(let target):
                        let chapterEntries = retained.filter { $0.key.chapterIndex == pending.chapterIndex }
                        let identity = chapterEntries[target.segmentIndex].key
                        let entries = segments.files.filter { $0.key >= identity }
                            .sorted { $0.key < $1.key }.map { ($0.value, Optional($0.key)) }
                        rebuild(resolved, entries, target.offset, target.chapterBase)
                    }
                }
                return
            }
            entries = retained.map { ($0.value, $0.key) }
        } else {
            let chapters = snapshot.playableChapters.sorted { $0.index < $1.index }
            guard let targetOffset = chapters.firstIndex(where: { $0.index == pending.chapterIndex }) else { return }
            let available = chapters[targetOffset...].compactMap { chapter -> (URL, SegmentBacklog.Identity?)? in
                guard let url = resolveURL(chapter.downloadUrl,
                                            snapshot.jobId, chapter.index) else { return nil }
                return (url, nil)
            }
            guard let targetURL = resolveURL(chapters[targetOffset].downloadUrl,
                                               snapshot.jobId, pending.chapterIndex),
                  available.first?.0 == targetURL else { return }
            selectChapters(chapters)
            entries = available
        }
        rebuild(pending, entries, pending.position, 0)
    }

    private func resolveRelativeSkip(
        _ request: ChapterRequest, snapshot: JobSnapshot, segments: PlaybackSegmentSession,
        isSegmentMode: Bool, resolveURL: @escaping (String?, String, Int) -> URL?,
        retry: @escaping () -> Void, cancel: @escaping () -> Void
    ) -> ChapterRequest? {
        let indexBase = isSegmentMode ? PlaybackSegmentSession.segmentManifestIndexOffset(snapshot) : 0
        let chapters = isSegmentMode || !snapshot.isTerminal
            ? snapshot.chapterProgress ?? snapshot.playableChapters : snapshot.playableChapters
        var canonicalIndices = Set(chapters.map { $0.index - indexBase })
        if isSegmentMode {
            canonicalIndices.insert(request.chapterIndex)
            canonicalIndices.formUnion(segments.files.keys.map(\.chapterIndex))
        }
        let indices = canonicalIndices.sorted()
        func duration(for index: Int) -> TimeInterval? {
            if isSegmentMode {
                return segments.confirmedEnd(for: index, snapshot: snapshot)
                    ?? measuredSkipDurations[index]
                    ?? (index < request.chapterIndex && !segments.files.keys.contains { $0.chapterIndex == index }
                        ? segments.estimatedDurations[index] : nil)
            }
            return measuredSkipDurations[index] ?? chapters.first { $0.index == index }?.durationSeconds
        }
        guard let resolution = ChapterPlaybackTimeline.resolveRelativePosition(
            chapter: request.chapterIndex, time: request.position, chapters: indices,
            waitForForwardDuration: !isSegmentMode, duration: duration
        ) else { cancel(); return nil }
        switch resolution {
        case let .target(index, time):
            var target = request
            target.chapterIndex = index
            target.position = time
            target.relativeSkip = isSegmentMode
            target.allowsFinalEndpoint = index == indices.last && duration(for: index).map { time >= $0 } == true
            return target
        case let .needsDuration(index):
            var urls: [URL] = []
            if isSegmentMode {
                let retained = segments.files.filter { $0.key.chapterIndex == index }.sorted { $0.key < $1.key }
                let entry = chapters.first { $0.index == index + indexBase }
                if entry?.status == "completed" || snapshot.state == "finished",
                   segments.startingPosition(for: index) == 0,
                   !retained.isEmpty,
                   retained.enumerated().allSatisfy({ $0.offset == $0.element.key.segmentIndex }) {
                    urls = retained.map(\.value)
                } else if let estimate = segments.estimatedDurations[index], estimate.isFinite, estimate > 0 {
                    measuredSkipDurations[index] = estimate
                    return resolveRelativeSkip(request, snapshot: snapshot, segments: segments,
                        isSegmentMode: true, resolveURL: resolveURL, retry: retry, cancel: cancel)
                }
            } else if let chapter = snapshot.playableChapters.first(where: { $0.index == index }),
                      let url = resolveURL(chapter.downloadUrl, snapshot.jobId, index) {
                urls = [url]
            }
            guard !urls.isEmpty else {
                if isSegmentMode || snapshot.isTerminal { cancel() }
                return nil
            }
            var applying = request
            applying.isApplying = true
            chapter = applying
            durationTask = Task { @MainActor [weak self] in
                guard let self else { return }
                var total: TimeInterval = 0
                for url in urls {
                    let time = try? await AVURLAsset(url: url).load(.duration)
                    guard !Task.isCancelled, self.chapter?.id == request.id else { return }
                    guard let time, let duration = PlaybackSegmentSession.validatedDurationSeconds(
                        time.seconds, isReadyToPlay: true) else { cancel(); return }
                    total += duration
                }
                self.measuredSkipDurations[index] = total
                self.chapter?.isApplying = false
                self.durationTask = nil
                retry()
            }
            return nil
        }
    }

    struct PendingNavigation: Equatable {
        let requestID: UUID
        let jobID: String
        let chapterIndex: Int
        var target: PlaybackNavigationTarget = .chapterTime(0)
    }
    func proportionalPosition(jobID: String?, chapterIndex: Int, duration: TimeInterval) -> TimeInterval? {
        guard let pending = proportional else { return nil }
        guard pending.jobID == jobID, pending.forChapterIndex == chapterIndex else {
            // Discard invalid ownership before waiting for asset duration.
            proportional = nil
            return nil
        }
        guard duration > 0 else { return nil }
        return max(0, min(1, pending.ratio)) * duration
    }


    func rebuild(
        _ request: ChapterRequest,
        entries: [(URL, SegmentBacklog.Identity?)],
        offset: TimeInterval,
        base: TimeInterval, queueSession: PlaybackQueueSession,
        segments: PlaybackSegmentSession, isSegmentMode: Bool, maximumAhead: Int,
        prepared: (TimeInterval, TimeInterval) -> Void,
        completed: @escaping (ChapterRequest) -> Void, failed: @escaping () -> Void
    ) {
        // Pause/resume can change intent while duration loading is suspended.
        // Always adopt the current request rather than its pre-await copy.
        guard var pending = chapter, pending.id == request.id,
              let queue = queueSession.player else { return }
        guard !entries.isEmpty else { return }
        pending.isApplying = true
        chapter = pending
        let seekID = UUID()
        activeID = seekID
        // Rebuild in document order. Walking the arrival-ordered queue can
        // consume a later chapter before the requested one. Segment files
        // remain retained; the target may live outside the bounded live queue.
        queue.removeAllItems()
        queueSession.clearOwnership()
        if isSegmentMode { segments.clearDeferred() }
        for (url, identity) in entries {
            if let identity, queue.items().count >= maximumAhead {
                segments.deferSegment(url: url, chapterIndex: identity.chapterIndex,
                               segmentIndex: identity.segmentIndex,
                               sentenceId: segments.sentenceIDs[identity])
            } else {
                let item = AVPlayerItem(url: url)
                queue.insert(item, after: nil)
                queueSession.register(ObjectIdentifier(item))
            }
        }
        guard let targetItem = queue.currentItem else {
            failed()
            return
        }
        segments.resumeWaiters()
        prepared(base, pending.position)
        queue.seek(to: CMTime(seconds: offset, preferredTimescale: 600),
                   toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, let current = self.chapter,
                      current.id == pending.id, self.activeID == seekID else { return }
                guard finished, queueSession.player?.currentItem === targetItem else {
                    failed()
                    return
                }
                self.chapter = nil
                self.activeID = nil
                self.measuredSkipDurations.removeAll()
                completed(current)
            }
        }
    }

    func performSeek(to target: TimeInterval, player: AVQueuePlayer, autoplay: Bool,
                     completed: @escaping (Bool, Bool) -> Void) {
        let seekID = UUID()
        activeID = seekID
        self.autoplay = autoplay
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.activeID == seekID else { return }
                let shouldResume = self.autoplay == true
                self.activeID = nil
                self.autoplay = nil
                completed(finished, shouldResume)
            }
        }
    }

    enum FullFileHandoff {
        case unrelated
        case waiting(terminal: Bool)
        case ready(playableOffset: Int, request: ChapterRequest)
    }
    func fullFileHandoff(snapshot: JobSnapshot, segmentMode: Bool) -> FullFileHandoff {
        guard let pending = chapter, pending.jobID == snapshot.jobId else { return .unrelated }
        let targetIndex = pending.chapterIndex
            + (segmentMode ? PlaybackSegmentSession.segmentManifestIndexOffset(snapshot) : 0)
        guard let target = snapshot.playableChapters.firstIndex(where: { $0.index == targetIndex }) else {
            return .waiting(terminal: snapshot.isTerminal)
        }
        // A completed suffix starts at local media time zero. If the original
        // producer wins the race before replacement, its complete file can
        // satisfy the original seconds without a text restart.
        var position = pending.startsAtGeneratedOrigin ? 0 : pending.position
        // The complete file is the end of the chapter: a seek that was waiting for audio beyond it lands on its end
        // instead of carrying the unreachable position into the rebuilt queue (the player clamps, the state did not).
        if let duration = snapshot.playableChapters[target].durationSeconds, duration.isFinite, duration > 0 {
            position = min(position, duration)
        }
        let navigationTarget: PlaybackNavigationTarget?
        if case .approximateTime = pending.navigationTarget { navigationTarget = .chapterTime(position) }
        else { navigationTarget = pending.navigationTarget }
        let request = ChapterRequest(id: pending.id, jobID: pending.jobID, chapterIndex: targetIndex,
                                     autoplay: pending.autoplay, position: position,
                                     readerPageRatio: pending.readerPageRatio,
                                     navigationTarget: navigationTarget, relativeSkip: pending.relativeSkip)
        return .ready(playableOffset: target, request: request)
    }

}
