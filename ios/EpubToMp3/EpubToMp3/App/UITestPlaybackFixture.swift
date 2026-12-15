import Foundation
#if os(iOS) && DEBUG
import AVFoundation
#endif

#if os(iOS)
@MainActor
enum UITestQueueFixture {
    /// `-uiTestQueueSeed` puts three paused conversions in the isolated queue, so reordering,
    /// resuming and removing can be driven without converting anything.
    static func installIfRequested(arguments: [String] = ProcessInfo.processInfo.arguments) {
        #if DEBUG
        // Only ever the throwaway queue of an isolated launch.
        guard arguments.contains("-uiTestQueueSeed"), AppIsolation.isActive, !AppIsolation.keepsState else { return }
        let queue = ConversionQueueStore()
        for name in ["Alpha", "Bravo", "Charlie"] {
            queue.add(id: "ui-test-queue-\(name)", title: "Queue \(name)", source: "/ui-test/\(name).epub")
            queue.pause("ui-test-queue-\(name)")
        }
        #endif
    }
}

@MainActor
enum UITestPlaybackFixture {
    static func installIfRequested(library: LibraryStore, player: AudioPlayer) {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-uiTestPlaybackFixture") else { return }
        #if DEBUG
        // The mini player needs a library entry, and an isolated launch starts without one.
        if AppIsolation.isActive, library.books.isEmpty { library.showUITestPlaceholderBook() }
        #endif
        let testReaderLocation = arguments.contains("-uiTestPlaybackReaderLocation")
        let chapterIndex = testReaderLocation ? 1 : 0
        let snapshotIndexBase: Int? = testReaderLocation ? 1 : nil

        if arguments.contains("-uiTestPlaybackLongChapters") {
            installLongChapters(library: library, player: player)
            return
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ui-test-playback.wav")
        try? makeWAV(seconds: 0.5, frequency: 440).write(to: url, options: .atomic)

        let chapter = JobSnapshot.Chapter(
            index: chapterIndex + (snapshotIndexBase ?? 0), name: "UI Test Chapter", status: "completed",
            downloadUrl: url.absoluteString, chars: 100, charsProcessed: 100,
            progressRatio: 1, durationSeconds: 0.5, startedAt: nil, completedAt: nil,
            textOffset: testReaderLocation ? 3_600 : nil
        )
        let fixtureBookID = playingBookID(arguments: arguments, library: library)
        let snapshot = JobSnapshot(
            jobId: testReaderLocation ? "embedded-\(fixtureBookID)" : "ui-test-playback",
            state: "finished", bookTitle: "UI Test Book",
            bookAuthor: nil, coverUrl: nil, coverMimeType: nil, engine: "fixture",
            voice: nil, language: "en", progressPercent: 100, chaptersTotal: 1,
            chaptersCompleted: 1, chapterProgress: [chapter], outputs: nil,
            logUrl: nil, error: nil, lastActivityAt: nil, chapterIndexBase: snapshotIndexBase
        )
        if testReaderLocation {
            ReaderProgressStore.save(bookId: fixtureBookID, chapterIndex: 0, offsetFraction: 0, characterOffset: 0)
        }
        PlaybackBindingStore.setCurrentlyPlaying(bookID: fixtureBookID, chapterIndex: chapterIndex, defaults: player.location.defaults)
        player.play(snapshot: snapshot, restoreAutoplay: !testReaderLocation)
    }

    /// `-uiTestPlaybackBookID <id>` picks which fixture book plays; default is the first.
    private static func playingBookID(arguments: [String], library: LibraryStore) -> String {
        if let flag = arguments.firstIndex(of: "-uiTestPlaybackBookID"), arguments.indices.contains(flag + 1) {
            return arguments[flag + 1]
        }
        return library.books.first?.id ?? "ui-test-book"
    }

    #if DEBUG
    static func restoreIfRequested(library: LibraryStore, player: AudioPlayer, settings: AppSettings,
                                   owner: AnyObject, onRestored: @escaping @MainActor () -> Void) -> Bool {
        guard AppIsolation.isActive, ProcessInfo.processInfo.arguments.contains("-uiTestAutoResumeFixture")
        else { return false }

        if library.books.isEmpty { library.showUITestPlaceholderBook() }
        guard let book = library.books.first, let root = AppIsolation.root else { return false }
        let url = root.appendingPathComponent("resume-fixture.wav")
        do {
            try makeWAV(seconds: 60, frequency: 440).write(to: url, options: .atomic)
        } catch {
            return false
        }
        let chapter = JobSnapshot.Chapter(
            index: 0, name: "Resume Fixture Chapter", status: "completed", downloadUrl: url.absoluteString,
            chars: 100, charsProcessed: 100, progressRatio: 1, durationSeconds: 60,
            startedAt: nil, completedAt: nil, textOffset: 0
        )
        let snapshot = JobSnapshot(
            jobId: "embedded-\(book.id)", state: "finished", bookTitle: book.title, bookAuthor: book.author,
            coverUrl: nil, coverMimeType: nil, engine: "fixture", voice: nil, language: "en",
            progressPercent: 100, chaptersTotal: 1, chaptersCompleted: 1, chapterProgress: [chapter],
            outputs: nil, logUrl: nil, error: nil, lastActivityAt: nil, chapterIndexBase: nil
        )
        player.location.bindPlayingBook(book.id, chapter: 0)
        player.services.resume.persist(snapshot: snapshot, chapterIndex: 0, sourceChapterIndex: 0,
            positionSeconds: 20, isPlaying: false, heard: true, force: true)
        PlaybackRelaunchRestoration.restore(bookID: book.id, player: player, owner: owner,
            isListeningActive: { false }, autoStart: .init(enabled: settings.resumePlaybackOnOpenStored),
            loadSnapshot: { snapshot }, onRestored: onRestored)
        if ProcessInfo.processInfo.arguments.contains("-uiTestInterruptAutoResume") {
            simulateInterruptionAfterAutoResume(player)
        }
        return true
    }
    private static func simulateInterruptionAfterAutoResume(_ player: AudioPlayer) {
        Task { @MainActor [weak player] in
            for _ in 0..<200 {
                guard let player else { return }
                if player.isPlaying {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    guard player.isPlaying else { return }
                    let session = AVAudioSession.sharedInstance()
                    NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: session,
                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: session,
                        userInfo: [
                            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                            AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue
                        ])
                    return
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }
    #endif

    /// Two locally generated tone chapters (70 s and 180 s) for the physical-device
    /// background/lock journey. No Piper, model or network is involved. Chapter
    /// names are fixed so UI tests can identify the active chapter.
    private static func installLongChapters(library: LibraryStore, player: AudioPlayer) {
        let specs: [(name: String, seconds: Double, frequency: Double)] = [
            ("BG Lock Chapter 1", 70, 440), ("BG Lock Chapter 2", 180, 660)
        ]
        let directory = FileManager.default.temporaryDirectory
        let chapters: [JobSnapshot.Chapter] = specs.enumerated().compactMap { index, spec in
            let url = directory.appendingPathComponent("ui-test-bg-lock-\(index + 1).wav")
            do { try makeWAV(seconds: spec.seconds, frequency: spec.frequency).write(to: url, options: .atomic) } catch {
                return nil
            }
            return JobSnapshot.Chapter(
                index: index, name: spec.name, status: "completed",
                downloadUrl: url.absoluteString, chars: 100, charsProcessed: 100,
                progressRatio: 1, durationSeconds: spec.seconds, startedAt: nil, completedAt: nil,
                textOffset: nil
            )
        }
        guard chapters.count == specs.count else { return }
        let fixtureBookID = library.books.first?.id ?? "ui-test-book"
        let snapshot = JobSnapshot(
            jobId: "ui-test-bg-lock-playback",
            state: "finished", bookTitle: "UI Test Book",
            bookAuthor: nil, coverUrl: nil, coverMimeType: nil, engine: "fixture",
            voice: nil, language: "en", progressPercent: 100, chaptersTotal: chapters.count,
            chaptersCompleted: chapters.count, chapterProgress: chapters, outputs: nil,
            logUrl: nil, error: nil, lastActivityAt: nil, chapterIndexBase: nil
        )
        PlaybackBindingStore.setCurrentlyPlaying(bookID: fixtureBookID, chapterIndex: 0)
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestNowPlayingLeafFixture") {
            // Chapter 1 is a part whose text splits into two subchapters, each half of its 70 s.
            player.nowPlayingLeaves.cached = { _ in nestedContentsBook }
        }
#endif
        // Starts playing like the short fixture: on the 16e a paused fixture
        // queue did not start from the full player's Play control.
        player.play(snapshot: snapshot, restoreAutoplay: true)
    }

#if DEBUG
    /// One chapter file holding a part and its two subchapters ("First" from the start, "Second" from the middle).
    private static let nestedContentsBook: EbookFulltext = {
        func entry(_ title: String, _ position: Double?, _ children: [EbookFulltext.TocEntry] = []) -> EbookFulltext.TocEntry {
            .init(title: title, level: 1, chapterIndex: 1, children: children,
                  heading: position.map { .init(title: title, position: $0) })
        }
        return EbookFulltext(jobId: "ui-test-bg-lock-playback", bookTitle: "UI Test Book", bookAuthor: nil,
                             chapters: [.init(index: 1, name: "Part", sourcePath: nil,
                                              text: String(repeating: "a", count: 1_000), html: nil, css: nil,
                                              charCount: 1_000, segments: nil)],
                             toc: [entry("Part", nil, [entry("First", 0), entry("Second", 0.5)])])
    }()
#endif

    private static func makeWAV(seconds: Double, frequency: Double) -> Data {
        let sampleRate: UInt32 = 8_000
        let sampleCount = Int(Double(sampleRate) * seconds)
        var pcm = Data(capacity: sampleCount * 2)
        for index in 0..<sampleCount {
            let phase = Double(index) / Double(sampleRate) * 2 * .pi * frequency
            var sample = Int16(sin(phase) * 2_000).littleEndian
            withUnsafeBytes(of: &sample) { pcm.append(contentsOf: $0) }
        }
        var wav = Data()
        wav.append(contentsOf: Array("RIFF".utf8))
        appendLittleEndian(UInt32(36 + pcm.count), to: &wav)
        wav.append(contentsOf: Array("WAVEfmt ".utf8))
        appendLittleEndian(UInt32(16), to: &wav)
        appendLittleEndian(UInt16(1), to: &wav)
        appendLittleEndian(UInt16(1), to: &wav)
        appendLittleEndian(sampleRate, to: &wav)
        appendLittleEndian(sampleRate * 2, to: &wav)
        appendLittleEndian(UInt16(2), to: &wav)
        appendLittleEndian(UInt16(16), to: &wav)
        wav.append(contentsOf: Array("data".utf8))
        appendLittleEndian(UInt32(pcm.count), to: &wav)
        wav.append(pcm)
        return wav
    }

    private static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var value = value.littleEndian
        withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
    }
}
#endif
