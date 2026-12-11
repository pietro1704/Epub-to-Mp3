import Foundation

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
        let base = state.job?.chapterIndexBase == 1 ? 1 : 0
        let reportedIndex = state.streamingChapterIndex ?? audio?.chapterIndex
        let reportedBase = Self.reportedIndexBase(job: state.job, usesSegmentQueue: state.usesSegmentQueue)
        guard let index = spoken?.chapterIndex ?? reportedIndex.map({ $0 - reportedBase })
                ?? queueChapter.map({ $0.index - base }),
              index >= 0 else { return nil }
        chapterIndex = index
        seconds = audio?.seconds ?? transport.clock.positionSeconds
        duration = audio?.duration ?? transport.clock.durationSeconds
        textOffset = state.usesSegmentQueue ? 0 : max(0, queueChapter?.textOffset ?? 0)
        self.audio = audio
        self.spoken = spoken
        playsWholeChapterFile = !state.usesSegmentQueue && queueChapter?.downloadUrl != nil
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
