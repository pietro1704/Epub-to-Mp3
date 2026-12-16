import Foundation

/// Owns resume persistence policy and its write throttle. Queue lifecycle stays
/// with AudioPlayer; persisted playing/loading state never activates transport.
/// Offline retention of heard chapters lives in `PlaybackArtifactRetention`.
@MainActor
final class PlaybackResumeStore {
    private let location: ReaderLocation
    private let resumeStore: ResumeStore
    private var lastResumePersist: Date = .distantPast
    private let rewind: PlaybackResumeRewind.Rewind
    /// The queue position a newly built queue is still seeking to its saved time.
    private var seekingToSavedTime: (jobId: String, chapterIndex: Int)?
    /// A position saved while playing resumes this many seconds earlier.
    nonisolated static let playingRewindSeconds: TimeInterval = ResumeMarker.playingRewindSeconds

    init(store: ResumeStore, location: ReaderLocation,
         rewind: @escaping PlaybackResumeRewind.Rewind = PlaybackResumeRewind.embeddedRewind) {
        self.location = location
        resumeStore = store
        self.rewind = rewind
    }

    /// Seconds a resume steps back inside this chapter after a pause (RESUME-REWIND-AFTER-PAUSE): converter-core
    /// decides from when the book was last heard, the book's own choices (`bookID`) and the app-wide settings.
    /// What the saved position already stepped back counts toward the rewind; converter-core also decides whether a
    /// position away from the saved one is the listener moving while paused.
    func rewindOnResume(jobId: String, chapterIndex: Int, positionSeconds: TimeInterval, bookID: String? = nil,
                        now: Date = Date()) -> TimeInterval {
        guard let marker = resumeStore.marker(jobId: jobId, chapterIndex: chapterIndex) else { return 0 }
        return PlaybackResumeRewind.seconds(
            pausedAt: marker.heardAt, now: now, positionSeconds: positionSeconds,
            savedPositionSeconds: marker.positionSeconds, alreadyRewoundSeconds: marker.rewoundSeconds,
            movedAfterPause: marker.movedAfterPause, bookID: bookID,
            defaults: resumeStore.backingDefaults ?? .standard, call: rewind)
    }

    func marker(jobId: String, chapterIndex: Int) -> ResumeMarker? { resumeStore.marker(jobId: jobId, chapterIndex: chapterIndex) }
    func saveBeforeTeardown(_ marker: ResumeMarker) {
        resumeStore.save(jobId: marker.jobId, chapterIndex: marker.chapterIndex, position: marker.positionSeconds)
    }

    /// Where `bookID` was last heard in its chapter `chapterIndex`, whichever job played it.
    func bookMarker(bookID: String, chapterIndex: Int) -> ResumeMarker? {
        resumeStore.marker(jobId: ResumeStore.bookJobId(bookID), chapterIndex: chapterIndex)
    }

    /// Makes `positionSeconds` of the book's `marker` the place the queue of `jobId` opens `chapterIndex` at.
    func adopt(_ marker: ResumeMarker, jobId: String, chapterIndex: Int, positionSeconds: TimeInterval) {
        resumeStore.adopt(marker, jobId: jobId, chapterIndex: chapterIndex, positionSeconds: positionSeconds)
    }

    /// A queue was just built at 0 s and seeks to the saved time of `chapterIndex`. Until a save sees that time,
    /// a paused save near 0 s (the app sent to the background right after it opened) is the queue's own start,
    /// not the listener's place, and must not replace the saved one (RESUME-EXACT-POSITION-ON-REOPEN).
    func queueSeeksToSavedTime(jobId: String, chapterIndex: Int) {
        seekingToSavedTime = (jobId, chapterIndex)
    }

    func persist(snapshot: JobSnapshot?, chapterIndex: Int, sourceChapterIndex: Int?,
                 positionSeconds: TimeInterval, isPlaying: Bool, heard: Bool = false,
                 audioTextOffset: Int = 0, estimatedTime: Bool = false, force: Bool) {
        // Queue offsets remain internal resume-marker keys. The app shell and
        // reader restore only source chapter identities, never an unresolved 0.
        guard let snapshot, let sourceChapterIndex, sourceChapterIndex >= 0 else { return }
        if let seek = seekingToSavedTime {
            if seek.jobId == snapshot.jobId, seek.chapterIndex == chapterIndex, !isPlaying, !heard,
               positionSeconds < 1 { return }
            seekingToSavedTime = nil
        }
        let now = Date()
        if !force, now.timeIntervalSince(lastResumePersist) < 5 { return }
        lastResumePersist = now
        let resumePosition = Self.positionForPersistedState(
            positionSeconds: positionSeconds,
            wasPlaying: isPlaying
        )
        resumeStore.save(
            jobId: snapshot.jobId,
            chapterIndex: chapterIndex,
            position: resumePosition,
            wasPlaying: isPlaying,
            heard: heard,
            rewoundSeconds: max(0, positionSeconds) - resumePosition,
            now: now
        )
        // The same place by the book's own chapter number: a relaunch rebuilds the queue as another job.
        if let bookID = location.playingBookID {
            resumeStore.save(
                jobId: ResumeStore.bookJobId(bookID),
                chapterIndex: sourceChapterIndex,
                position: resumePosition,
                wasPlaying: isPlaying,
                heard: heard,
                rewoundSeconds: max(0, positionSeconds) - resumePosition,
                audioTextOffset: audioTextOffset,
                estimatedTime: estimatedTime,
                now: now
            )
        }
        location.playingChapter = sourceChapterIndex
    }

    /// Where the audio being heard starts in its chapter text, and whether its clock is an estimate: a streamed
    /// listening counts time on the whole chapter, which is measured only when it started at the chapter's top.
    static func audioOrigin(snapshot: JobSnapshot?, playbackChapters: [JobSnapshot.Chapter], queueOffset: Int,
                            segmentMode: Bool, segmentStartSeconds: TimeInterval) -> (textOffset: Int, estimated: Bool) {
        if segmentMode { return (0, segmentStartSeconds > 0) }
        let chapter = PlaybackChapterQueue.chapterValue(snapshot: snapshot, playbackChapters: playbackChapters,
            currentChapterIndex: queueOffset, isSegmentMode: false)
        return (chapter?.textOffset ?? 0, false)
    }

    static func sourceChapterIndex(snapshot: JobSnapshot?, playbackChapters: [JobSnapshot.Chapter],
                                   queueOffset: Int, segmentMode: Bool, segmentChapterIndex: Int) -> Int? {
        guard snapshot != nil else { return nil }
        if segmentMode { return segmentChapterIndex >= 0 ? segmentChapterIndex : nil }
        return PlaybackChapterQueue.chapterValue(snapshot: snapshot, playbackChapters: playbackChapters,
            currentChapterIndex: queueOffset, isSegmentMode: false)?.index
    }

    nonisolated static func positionForPersistedState(
        positionSeconds: TimeInterval,
        wasPlaying: Bool
    ) -> TimeInterval {
        let position = max(0, positionSeconds)
        return wasPlaying ? max(0, position - playingRewindSeconds) : position
    }

    nonisolated static func markerBeforeTeardown(
        jobId: String?,
        chapterIndex: Int,
        positionSeconds: TimeInterval
    ) -> ResumeMarker? {
        guard let jobId,
              positionSeconds.isFinite,
              positionSeconds > 1.0 else { return nil }
        return ResumeMarker(
            jobId: jobId,
            chapterIndex: chapterIndex,
            positionSeconds: positionSeconds,
            updatedAt: .distantPast
        )
    }

    /// UserDefaults key holding the `BookEntity.id` of the book that was
    /// most recently bound to playback via `PlaybackBindingStore`.
    /// Written when the user begins playback so the shell can rehydrate
    /// after a cold launch. Centralised here so the rest of the app
    /// shares a single source of truth.
    /// `nonisolated` — a plain string constant carries no actor state,
    /// so it must be referenceable from any context (tests, nonisolated
    /// call sites) without a Swift-6 main-actor-isolation warning.
    nonisolated static let currentBookIDDefaultsKey = ReaderLocation.Key.playingBook

    /// Companion key — zero-based chapter index of the resumed book.
    nonisolated static let currentChapterIndexDefaultsKey = ReaderLocation.Key.playingChapter
}
