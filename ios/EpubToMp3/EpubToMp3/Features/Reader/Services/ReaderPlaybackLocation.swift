import Foundation
import os

/// Where "Go to reading" lands, decided once for every Apple client: the narrated passage, else the start of
/// the playing chapter, else the saved reading position. Audio proven to be another book's moves nothing.
@MainActor
enum ReaderGoToReadingTarget {
    case narration(ReaderPlaybackLocation)
    case chapterStart(Int)
    case savedPosition
    /// The audio counts chapters as the converter does: following it would leave the saved position again.
    case savedPositionNotFollowing
    case otherBook

    private static let log = Logger(subsystem: "epub2mp3", category: "ReaderGoToReading")

    init(player: AudioPlayer, bookID: String, outputs: RustConversionOutputStore = .shared) {
        guard player.location.playingBookID == bookID else {
            self = Self.saved(reason: "the book is not the one playing")
            return
        }
        var proven = false
        if !player.isUsingSpeechFallback, let jobID = player.snapshot?.jobId {
            // An embedded job, or one this reader's own listening started.
            let bound = player.playbackClock.audioOutput.bookID(for: jobID)
            switch bound.map({ ReaderAudioOwnership.readerAxis(bookID: $0) })
                ?? ReaderAudioOwnership(jobID: jobID, rustOutputs: outputs) {
            case .readerAxis(let owner) where owner != bookID,
                 .converterAxis(let owner) where owner != bookID:
                self = .otherBook
                return
            case .converterAxis where player.playbackClock.audioOutput.translatesChapters(ofConverterJob: jobID):
                proven = true
            case .converterAxis:
                Self.log.notice("go to reading: saved position (audio on the converter's chapter axis)")
                self = .savedPositionNotFollowing
                return
            case .readerAxis: proven = true
            case .unrecorded: break
            }
        }
        if !proven, !player.isPlaybackForReaderBook(bookID) {
            self = Self.saved(reason: "the audio is not known to be this book's")
        } else if let location = ReaderPlaybackLocation(player: player) {
            self = .narration(location)
        } else if let index = ReaderPlaybackLocation.chapterIndex(player: player) {
            Self.log.notice("go to reading: chapter start (narrated passage unknown)")
            self = .chapterStart(index)
        } else {
            self = Self.saved(reason: "playing chapter unknown")
        }
    }

    private static func saved(reason: String) -> ReaderGoToReadingTarget {
        log.notice("go to reading: saved position (\(reason, privacy: .public))")
        return .savedPosition
    }
}

/// Captures the position before dismissing the player or loading a reader.
@MainActor
struct ReaderPlaybackLocation {
    let chapterIndex: Int
    let seconds: TimeInterval
    let duration: TimeInterval
    let textOffset: Int
    let audio: PlaybackAudioOutput.Position?
    let spoken: SpeechFallbackPlayer.SpokenWord?
    /// True when the chapter clock counts from the start of a whole chapter file. A streamed listening counts
    /// from where it was started, so its clock alone does not say where in the chapter the narration is.
    let playsWholeChapterFile: Bool

    init?(player: AudioPlayer) {
        let transport = player.captureTransportSample()
        let state = transport.content
        let audio = player.playbackClock.audioOutput.position ?? player.restingAudioOutput
        let spoken = state.source == .speech ? player.speechOutput.spokenWord : nil
        // Guessing from the chapter clock here can name another page, at every chunk boundary.
        guard audio != nil || spoken != nil || !player.playbackClock.audioOutput.isBetweenItems else { return nil }
        let queueChapter = state.chapter
        guard let index = Self.chapterIndex(state: state, audio: audio, spoken: spoken,
                                            output: player.playbackClock.audioOutput) else { return nil }
        chapterIndex = index
        seconds = audio?.seconds ?? transport.clock.positionSeconds
        duration = audio?.duration ?? transport.clock.durationSeconds
        textOffset = state.usesSegmentQueue ? 0 : max(0, queueChapter?.textOffset ?? 0)
        self.audio = audio
        self.spoken = spoken
        playsWholeChapterFile = !state.usesSegmentQueue && queueChapter?.downloadUrl != nil
    }

    /// The playing chapter alone, known even while the narrated passage is not.
    static func chapterIndex(player: AudioPlayer) -> Int? {
        let state = player.captureTransportSample().content
        return chapterIndex(state: state,
                            audio: player.playbackClock.audioOutput.position ?? player.restingAudioOutput,
                            spoken: state.source == .speech ? player.speechOutput.spokenWord : nil,
                            output: player.playbackClock.audioOutput)
    }

    private static func chapterIndex(state: PlaybackTransportState.Content, audio: PlaybackAudioOutput.Position?,
                                     spoken: SpeechFallbackPlayer.SpokenWord?,
                                     output: PlaybackAudioOutput) -> Int? {
        let base = state.job?.chapterIndexBase == 1 ? 1 : 0
        let reportedBase = reportedIndexBase(job: state.job, usesSegmentQueue: state.usesSegmentQueue)
        func translated(_ chapter: Int) -> Int? { output.readerChapter(chapter, jobID: state.job?.jobId) }
        let reported: Int?
        if let spoken {
            reported = spoken.chapterIndex
        } else if let streaming = state.streamingChapterIndex {
            // Segment playback already counts chapters as the reader does.
            reported = state.usesSegmentQueue ? streaming - reportedBase : translated(streaming - reportedBase)
        } else if let audio {
            // Confirmed output is already on the reader's axis.
            reported = audio.chapterIndex - reportedBase
        } else {
            reported = state.chapter.flatMap { translated($0.index - base) }
        }
        guard let index = reported, index >= 0 else { return nil }
        return index
    }

    /// Segment playback reports a reader index; a whole-file queue reports a snapshot index.
    static func reportedIndexBase(job: JobSnapshot?, usesSegmentQueue: Bool) -> Int {
        !usesSegmentQueue && job?.chapterIndexBase == 1 ? 1 : 0
    }

    func characterOffset(chapterText: String, renderedText: String) -> Int {
        confirmedCharacterOffset(chapterText: chapterText, renderedText: renderedText)
            ?? Self.estimatedOffset(seconds: seconds, duration: duration,
                                    textOffset: textOffset, sourceCount: chapterText.unicodeScalars.count,
                                    renderedCount: (renderedText as NSString).length)
    }

    /// The EPUB highlight already uses Rust's narration projection, which excludes unspoken HTML
    /// metadata. Audio anchors are on that same scalar axis. Rendered offsets remain UIKit UTF-16.
    func characterOffset(chapter: EbookFulltext.Chapter, renderedText: String) -> Int {
        guard audio?.alignment != nil, let html = chapter.html else {
            return characterOffset(chapterText: chapter.text, renderedText: renderedText)
        }
        let source = Self.narrationSource(chapter: chapter, html: html)
        return characterOffset(chapterText: source, renderedText: renderedText)
    }

    /// Pairing, page lookup and reveal can all ask about the same chapter on one playback tick.
    private static var lastNarrationSource: (index: Int, text: String, html: String, source: String)?

    private static func narrationSource(chapter: EbookFulltext.Chapter, html: String) -> String {
        if let cached = lastNarrationSource, cached.index == chapter.index, cached.text == chapter.text,
           cached.html == html { return cached.source }
        let source = SyncEngine.timing(chapterIndex: chapter.index, text: chapter.text, narrationHTML: html)?
            .sourceText ?? chapter.text
        lastNarrationSource = (chapter.index, chapter.text, html, source)
        return source
    }

    /// The narrated character as the audio itself reports it (a measured word, the narrated chunk's anchor or
    /// the system voice's word); nil when only the chapter clock could estimate it.
    func confirmedCharacterOffset(chapterText: String, renderedText: String) -> Int? {
        // What the audio itself says comes before any chapter-wide estimate, which can run pages ahead.
        if let audio, let alignment = audio.alignment {
            if let heard = alignment.startedWord(by: audio.itemSeconds),
               let range = ReaderSpokenTextResolver.word(heard.word, passage: heard.passage,
                                                         chapterText: chapterText, renderedText: renderedText) {
                return range.location
            }
            if let narrated = alignment.narratedChunk(itemSeconds: audio.itemSeconds, itemDuration: audio.itemDuration),
               let location = ReaderSpokenTextResolver.chunkTimeline(narrated.anchor, chapterText: chapterText,
                    renderedText: renderedText)?.location(itemSeconds: narrated.seconds, itemDuration: narrated.duration) {
                return location
            }
        }
        let rendered = renderedText as NSString
        if let spoken, !spoken.text.isEmpty {
            let occurrence = rendered.range(of: spoken.text)
            if occurrence.location != NSNotFound, NSMaxRange(spoken.range) <= occurrence.length,
               rendered.range(of: spoken.text, range: NSRange(location: NSMaxRange(occurrence),
                length: rendered.length - NSMaxRange(occurrence))).location == NSNotFound {
                return occurrence.location + spoken.range.location
            }
        }
        return nil
    }

    static func estimatedOffset(seconds: Double, duration: Double, textOffset: Int,
                                sourceCount: Int, renderedCount: Int) -> Int {
        guard renderedCount > 0 else { return 0 }
        let start = Double(min(max(0, textOffset), max(1, sourceCount))) / Double(max(1, sourceCount))
        let progress = seconds.isFinite && duration.isFinite && duration > 0 ? min(1, max(0, seconds / duration)) : 0
        return min(renderedCount - 1, Int((start + (1 - start) * progress) * Double(renderedCount)))
    }
}
