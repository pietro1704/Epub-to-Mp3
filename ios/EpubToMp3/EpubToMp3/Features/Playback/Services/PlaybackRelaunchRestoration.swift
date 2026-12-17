import Foundation

/// Rebuilds a paused local queue from the durable artifact manifest after a
/// relaunch, so the mini player, expanded player, widget and lock-screen
/// controls are useful immediately without restarting conversion or claiming
/// the user's audio session. One implementation serves iOS and the Mac.
@MainActor
enum PlaybackRelaunchRestoration {
    /// Resolves the book to restore: the last played book, else the open reader.
    private static func currentBookID(location: ReaderLocation) -> String? {
        location.playingBookID ?? location.readingBookID
    }

    static func restore(
        settings: AppSettings,
        library: LibraryStore,
        player: AudioPlayer,
        owner: AnyObject,
        isListeningActive: @escaping @MainActor () -> Bool = { false },
        onRestored: @escaping @MainActor () -> Void
    ) {
        let gate = player.claimColdLaunchPlayback()
            ? PlaybackAutoStart.Gate(enabled: settings.resumePlaybackOnOpenStored)
            : nil
        guard let bookID = currentBookID(location: player.location) else { return }
        let engine = settings.primaryEngine
        let savedChapter = player.location.playingBookID == bookID ? player.location.playingChapter : nil
        restore(
            bookID: bookID, player: player, owner: owner,
            isListeningActive: isListeningActive,
            autoStart: gate,
            loadSnapshot: {
                await persistedSnapshot(
                    bookID: bookID, engine: engine,
                    conversionJobID: library.books.first(where: { $0.id == bookID })?.lastJobId,
                    savedChapter: savedChapter,
                    converterMap: player.playbackClock.audioOutput.converterChapterMap)
            },
            onRestored: onRestored)
    }

    /// Test seam: the snapshot loader is the only part that touches disk.
    static func restore(
        bookID: String,
        player: AudioPlayer,
        owner: AnyObject,
        isListeningActive: @escaping @MainActor () -> Bool,
        autoStart: PlaybackAutoStart.Gate? = nil,
        loadSnapshot: @escaping @MainActor () async -> JobSnapshot?,
        onRestored: @escaping @MainActor () -> Void
    ) {
        let location = player.location
        Task { [weak owner] in
            guard owner != nil else { return }
            let snapshot = await loadSnapshot()
            // The owner may be gone, a listening start may have begun, or the
            // user may have switched book while the manifest was read.
            guard owner != nil, !isListeningActive(), player.snapshot == nil,
                  currentBookID(location: location) == bookID, let snapshot else { return }
            let readerChapter = location.readingBookID == bookID ? location.readerChapter : nil
            let playingChapter = location.playingBookID == bookID ? location.playingChapter : nil
            let resume = player.services.resume
            let marker = playingChapter.flatMap { resume.bookMarker(bookID: bookID, chapterIndex: $0) }
            // A chapter saved before places were kept per book has no time of its own: the queue's marker decides.
            let saved = playingChapter.map { chapter in
                PlaybackResumeTarget.Saved(
                    chapterIndex: chapter, positionSeconds: marker?.positionSeconds ?? 0,
                    textOffset: marker?.audioTextOffset ?? 0, estimated: marker?.estimatedTime ?? true)
            }
            // converter-core maps the saved place onto the audio found on disk and never lets another chapter
            // stand in for the one that was heard (RESUME-EXACT-POSITION-ON-REOPEN). Without that chapter's audio
            // nothing is loaded: Play then starts the listening from the reader's page, as for a book with no audio.
            guard let target = PlaybackResumeTarget.target(
                saved: saved, readerChapterIndex: readerChapter,
                queue: snapshot.playableChapters.map {
                    PlaybackResumeTarget.Queued(chapterIndex: $0.index, textOffset: $0.textOffset ?? 0)
                }) else { return }
            // The book's own marker is the newest place: the rebuilt queue opens at the time converter-core chose,
            // not at one its job kept from an earlier listening.
            if let marker {
                resume.adopt(marker, jobId: snapshot.jobId, chapterIndex: target.queueIndex,
                             positionSeconds: target.positionSeconds)
            }
            if marker != nil, !target.exact {
                NSLog("Playback restore: chapter queue position %ld opens at an approximate time (%.1f s)",
                      target.queueIndex, target.positionSeconds)
            }
            player.play(snapshot: snapshot, startingAt: target.queueIndex, restoreAutoplay: false)
            onRestored()
            // AUTO-RESUME-PLAYBACK-ON-OPEN-20261209: converter-core decides, once the restored seek landed.
            if let autoStart {
                PlaybackAutoStart.startWhenRestored(
                    player: player, jobID: snapshot.jobId, saved: saved, target: target,
                    chapters: snapshot.playableChapters, gate: autoStart, isListeningActive: isListeningActive)
            }
        }
    }

    /// The audio on disk a relaunch rebuilds the queue from.
    static func persistedSnapshot(
        bookID: String, engine: String, conversionJobID: String?, savedChapter: Int?,
        converterMap: (String) async -> ReaderConversionChapterMap?
    ) async -> JobSnapshot? {
        let retained = try? await LocalAudioArtifactStore.shared.playableSnapshot(
            bookID: bookID, engine: engine, voice: "auto", language: nil)
        let converted: JobSnapshot?
        if let conversionJobID {
            converted = await Task.detached(priority: .utility) {
                AudiobookDownloadStorage.restoredPlaybackSnapshot(
                    jobId: conversionJobID,
                    conversionSnapshot: RustConversionCoordinator.persistedSnapshot(jobID: conversionJobID))
            }.value
        } else {
            converted = nil
        }
        let restored = LocalAudioPlaybackRestoration.snapshot(
            bookID: bookID, conversionJobID: conversionJobID, retained: retained, converted: converted)
        // The last job may start after the heard chapter, whose finished file an older job still keeps.
        // Read only: the queue is that file and what follows it, made with the last job's options. It is
        // named after the last job, which is how Play recognizes a restored queue as this book's.
        guard let savedChapter, let conversionJobID,
              restored?.playableChapters.contains(where: { $0.index == savedChapter }) != true,
              let ready = await ReadyChapterAudio.find(
                from: savedChapter, bookID: bookID, recordedBy: conversionJobID, converterMap: converterMap)
        else { return restored }
        var snapshot = ready.finishedSnapshot
        snapshot.jobId = conversionJobID
        return snapshot
    }
}
