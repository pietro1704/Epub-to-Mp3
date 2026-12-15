import AVFoundation
import Foundation
import MediaPlayer
#if canImport(UIKit)
import UIKit
#endif

/// Applies confirmed queue facts to clocks, resume/artifact persistence and
/// native publication. It owns no transport intent and grants no autoplay.
@MainActor
final class PlaybackObservation {
    struct State {
        let snapshot: JobSnapshot?
        let isPlaying: Bool
        let isSeeking: Bool
        let segmentMode: Bool
        /// True while on-device synthesis may still deliver more audio.
        var isAwaitingSynthesis = false
        static let empty = State(snapshot: nil, isPlaying: false, isSeeking: false, segmentMode: false)
    }
    struct Actions {
        let state: () -> State
        let transportSample: () -> PlaybackTransportState.Sample?
        let playing: (Bool) -> Void
        let paused: (Bool) -> Void
        let streamingChapter: (Int?) -> Void
        let structuralChange: () -> Void
        let pause: () -> Void
        let checkStall: (_ now: TimeInterval) -> Void
        let resolveURL: (String?, String?, Int?) -> URL?
        /// A queue item AVFoundation could not load; the flag says no later item is queued.
        var itemFailed: (_ isLastItem: Bool) -> Void = { _ in }
    }
    private let queueSession: PlaybackQueueSession
    private let segments: PlaybackSegmentSession
    private let chapterSession: PlaybackChapterSession
    private let seeking: PlaybackSeekExecution
    private let navigation: ChapterNavigationDecision
    private let journeys: PlaybackJourneyRecorder
    private let resumePersistence: PlaybackResumeStore
    private let retention: PlaybackArtifactRetention
    private let playbackClock: PlaybackClock
    private let broadcast: PlaybackBroadcast
    private let nowPlayingPublication: NowPlayingPublication
    private let sleepTimer: SleepPlaybackTimer
    private let actions: Actions
    private let speechAlignment = PlaybackSpeechAlignment()
    private var stallWatch: Task<Void, Never>?
    deinit { stallWatch?.cancel() }

    /// Ends by itself once the queue is torn down.
    private func watchForStalls() {
        stallWatch?.cancel()
        stallWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.actions.checkStall(ProcessInfo.processInfo.systemUptime)
                if self.player == nil { return }
            }
        }
    }
    init(queue: PlaybackQueueSession, segments: PlaybackSegmentSession, chapters: PlaybackChapterSession,
         seeking: PlaybackSeekExecution, navigation: ChapterNavigationDecision, journeys: PlaybackJourneyRecorder,
         resume: PlaybackResumeStore, retention: PlaybackArtifactRetention, clock: PlaybackClock, broadcast: PlaybackBroadcast,
         publication: NowPlayingPublication, sleepTimer: SleepPlaybackTimer, actions: Actions) {
        queueSession = queue
        self.segments = segments
        chapterSession = chapters
        self.seeking = seeking
        self.navigation = navigation
        self.journeys = journeys
        resumePersistence = resume
        self.retention = retention
        playbackClock = clock
        self.broadcast = broadcast
        nowPlayingPublication = publication
        self.sleepTimer = sleepTimer
        self.actions = actions
    }
    private var snapshot: JobSnapshot? { actions.state().snapshot }
    private var isPlaying: Bool { actions.state().isPlaying }
    private var isSeeking: Bool { actions.state().isSeeking }
    private var isSegmentMode: Bool { actions.state().segmentMode }
    private var currentChapterIndex: Int { queueSession.currentChapterIndex }
    private var player: AVQueuePlayer? { queueSession.player }
    private var positionSeconds: TimeInterval {
        get { playbackClock.positionSeconds }
        set { playbackClock.update(positionSeconds: newValue) }
    }
    private var durationSeconds: TimeInterval {
        get { playbackClock.durationSeconds }
        set { playbackClock.update(durationSeconds: newValue) }
    }
    var playbackChapterURLs: [URL?]? {
        guard let snapshot else { return nil }
        let chapters = chapterSession.chapters.isEmpty ? snapshot.playableChapters : chapterSession.chapters
        return chapters.map {
            actions.resolveURL($0.downloadUrl, snapshot.jobId, $0.index)
        }
    }

    /// Canonical chapter title for every playback surface: mini player,
    /// expanded player, Now Playing, lock screen and widget.
    var effectiveChapterTitle: String {
        snapshot?.preparationDetail ?? navigation.effectiveTitle(snapshot: snapshot, playbackChapters: chapterSession.chapters,
            currentChapterIndex: currentChapterIndex, isSegmentMode: isSegmentMode)
    }
    var currentChapterValue: JobSnapshot.Chapter? {
        PlaybackChapterQueue.chapterValue(snapshot: snapshot, playbackChapters: chapterSession.chapters,
            currentChapterIndex: currentChapterIndex, isSegmentMode: isSegmentMode)
    }

    func requestRetentionForAudibleChapter() {
        retention.recordAudibleChapter(player: player, snapshot: snapshot, isSegmentMode: isSegmentMode,
            segments: segments, playbackChapters: chapterSession.chapters, currentChapterIndex: currentChapterIndex,
            resolveURL: { self.actions.resolveURL($0, $1, $2) })
    }

    func recordAudibleAudioIfNeeded(renderedSeconds: TimeInterval) {
        journeys.recordAudibleAudioIfNeeded(
            audible: PlaybackJourneyRecorder.hasAudibleOutput(timeControlStatus: player?.timeControlStatus, renderedSeconds: renderedSeconds))
    }

    // MARK: Observers

    func attachObservers() {
        watchForStalls()
        playbackClock.audioOutput.didMountQueue(for: snapshot?.jobId)
        queueSession.observe(time: { [weak self] in self?.observePlaybackTime($0, from: $1) },
            finished: { [weak self] in self?.handleFinishedItem($0) },
            itemChanged: { [weak self] in
                guard let self else { return }
                guard !self.isSeeking else { return }
                // Drop a previous chapter's proportional seek before any new
                // duration may apply it to the wrong text anchor.
                self.seeking.pending.proportional = nil
                // A skipped or failed item posts no end notification. Refill here too, or an emptied
                // queue strands the buffered audio while the producer waits for capacity.
                if self.isSegmentMode { self.queueSession.drainSegments(self.segments) }
                let changed = self.queueSession.reconcileChapter(segmentMode: self.isSegmentMode, segments: self.segments, chapterURLs: { self.playbackChapterURLs })
                self.publishCurrentChapter(auto: changed)
                self.updateNowPlayingInfo()
            }, duration: { [weak self] duration in
                guard let self else { return }
                self.durationSeconds = self.isSegmentMode ? self.segments.chapterDuration : duration
                self.seeking.applyPendingProportionalSeek()
                self.updateNowPlayingInfo()
            }, outputChanged: { [weak self] isRendering in
                guard let self else { return }
                let state = self.actions.state()
                self.queueSession.starvation.update(
                    wantsAudio: state.isPlaying && state.segmentMode,
                    awaitingSynthesis: state.isAwaitingSynthesis, isRendering: isRendering)
            }, itemFailed: { [weak self] isLast in self?.actions.itemFailed(isLast) })
    }

    func observePlaybackTime(_ time: CMTime, from player: AVQueuePlayer) {
        guard player === self.player else { return }
        let rawTime = time.seconds.isFinite ? time.seconds : 0
        self.requestRetentionForAudibleChapter()
        self.recordAudibleAudioIfNeeded(renderedSeconds: rawTime)
        queueSession.updateClock(rawTime: rawTime, seeking: isSeeking, segmentMode: isSegmentMode,
            segments: segments, snapshot: { self.snapshot })
        let item = player.currentItem
        if let chapter = PlaybackResumeStore.sourceChapterIndex(snapshot: snapshot,
            playbackChapters: chapterSession.chapters, queueOffset: currentChapterIndex,
            segmentMode: isSegmentMode, segmentChapterIndex: segments.chapterIndex) {
            let alignment = speechAlignment.current(item)
            playbackClock.audioOutput.sample(item: item.map(ObjectIdentifier.init), seconds: rawTime,
                isOutputting: isPlaying && !isSeeking && player.timeControlStatus == .playing
                    && !player.isMuted && player.volume > 0 && item?.status == .readyToPlay,
                position: .init(chapterIndex: chapter, seconds: positionSeconds, duration: durationSeconds,
                    sentenceID: queueSession.activeSentenceId, itemSeconds: rawTime,
                    itemDuration: item?.duration.seconds ?? 0, alignment: alignment),
                isReady: !speechAlignment.isReading)
        } else { playbackClock.audioOutput.clear() }
        // Item C — fire a queued proportional seek the first
        // tick after AVPlayer publishes duration. Without this
        // a play tap during "From the current page" right after
        // chapter switch lands at 0 (duration was still NaN at
        // call time).
        self.seeking.applyPendingProportionalSeek()
        self.broadcastPosition()
        self.persistResumePoint(force: false)
        self.sleepTimer.tick(player: self.player, pause: { self.actions.pause() })
        // Refresh lock-screen / Control Center scrubber at ~1 Hz.
        // Calling this on every 250ms tick is wasteful; the system
        // only re-renders the widget at ~1 Hz anyway.
        if nowPlayingPublication.shouldPublishTick() { updateNowPlayingInfo() }
    }

    func handleFinishedItem(_ item: AVPlayerItem) {
        switch queueSession.finish(item, segmentMode: isSegmentMode, segments: segments,
            snapshot: { self.snapshot }, chapterCount: {
                self.chapterSession.chapters.isEmpty ? (self.snapshot?.playableChapters.count ?? 0) : self.chapterSession.chapters.count
            }, chapterURLs: { self.playbackChapterURLs }) {
        case .chapterAdvanced:
            publishCurrentChapter(auto: true)
            updateNowPlayingInfo()
        case .ended:
            actions.playing(false)
            actions.paused(false)
            updateNowPlayingInfo()
        case nil: break
        }
    }

    /// Build the Now Playing metadata dict. Extracted from
    /// `updateNowPlayingInfo()` so tests can assert on the metadata
    /// directly: `MPNowPlayingInfoCenter.default().nowPlayingInfo`
    /// does not round-trip reads in a headless xctest host (macOS or
    /// iOS simulator), so asserting through the singleton is flaky.
    func makeNowPlayingInfo() -> [String: Any] {
        guard let state = actions.transportSample() else { return [:] }
        return nowPlayingPublication.makeInfo(state)
    }

    func audioSeconds(forTimeline seconds: TimeInterval) -> TimeInterval {
        guard let state = actions.transportSample() else { return seconds }
        return nowPlayingPublication.audioSeconds(forTimeline: seconds, state)
    }

    func updateNowPlayingInfo() {
        guard let state = actions.transportSample() else { return }
        nowPlayingPublication.publish(state)
    }

    func updateReaderChapterTitle(_ title: String, for index: Int) {
        guard !title.isEmpty else { return }
        navigation.updateReaderChapterTitle(title, for: index)
        actions.structuralChange()
    }

    /// Installs every canonical TOC title as soon as the book is parsed.
    /// Conversion and playback can start before a reader controller exists,
    /// so this must not depend on a chapter becoming visible in the reader.
    func updateReaderChapterTitles(_ chapters: [EbookFulltext.Chapter]) {
        if navigation.updateReaderChapterTitles(chapters) { actions.structuralChange() }
    }

    /// Push the current-chapter value to all open AsyncStream
    /// subscribers. The `auto` flag controls whether VoiceOver gets a
    /// spoken announcement of the new chapter title — only true for
    /// auto-advance from the AVQueuePlayer's own auto-advance signal
    /// (KVO + end-of-item notification). User-initiated chapter
    /// changes (play, next, previous, TOC tap) already have the
    /// VoiceOver focus on a control that announces its own state, so
    /// announcing here would cause a double-speak.
    func publishCurrentChapter(auto: Bool = false) {
        let value = currentChapterValue
        actions.streamingChapter(isSegmentMode ? currentChapterIndex : value?.index)
        broadcast.publishChapter(value)
        #if os(iOS)
        if auto, let title = value?.displayTitle, !title.isEmpty {
            UIAccessibility.post(notification: .announcement, argument: title)
        }
        #endif
    }

    func broadcastPosition() {
        broadcast.publishPosition(positionSeconds)
    }

    func persistResumePoint(force: Bool) {
        let origin = PlaybackResumeStore.audioOrigin(snapshot: snapshot, playbackChapters: chapterSession.chapters,
            queueOffset: currentChapterIndex, segmentMode: isSegmentMode,
            segmentStartSeconds: segments.startingPosition(for: segments.chapterIndex))
        resumePersistence.persist(snapshot: snapshot, chapterIndex: currentChapterIndex,
            sourceChapterIndex: PlaybackResumeStore.sourceChapterIndex(snapshot: snapshot,
                playbackChapters: chapterSession.chapters, queueOffset: currentChapterIndex,
                segmentMode: isSegmentMode, segmentChapterIndex: segments.chapterIndex),
            positionSeconds: positionSeconds, isPlaying: isPlaying,
            audioTextOffset: origin.textOffset, estimatedTime: origin.estimated, force: force)
    }

    func setSegmentChapterEstimate(_ duration: TimeInterval, forChapterIndex chapterIndex: Int, startingRatio: Double = 0) {
        guard duration.isFinite, duration > 0 else { return }
        segments.estimate(duration, chapter: chapterIndex, startingRatio: startingRatio)
        if isSegmentMode, segments.chapterIndex == chapterIndex {
            durationSeconds = player.map { segments.observeDuration(queue: $0, snapshot: snapshot) }
                ?? segments.chapterDuration
        }
    }
}
