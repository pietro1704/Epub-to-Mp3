import Combine
import Foundation
import PDFKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Paints the narrated passage on a PDF page for the iOS and Mac readers. The PDF's own highlight list is the only
/// thing it changes: it never turns the page, so following stays with `ReaderNarrationFollower`.
@MainActor
final class PDFNarrationHighlight {
    /// What one native PDF reader shows.
    struct Surface {
        let bookID: @MainActor () -> String?
        /// `nil` while no PDF is on screen.
        let pdfView: @MainActor () -> PDFView?
        let audioMap: @MainActor () -> PDFReadingAudioMap?
    }

    private let player: AudioPlayer
    private let settings: AppSettings?
    private let surface: Surface
    private var observers: Set<AnyCancellable> = []
    private let sync = SyncEngine()
    private var timingIdentity: (chapter: Int, duration: Double)?
    private var sentenceRanges: [String: NSRange] = [:]
    /// The streamed chunk being spoken, found once in its chapter's text.
    private var anchoredChunk: (chapter: Int, anchor: SpeechAudioAlignment.ChunkAnchor,
                                timeline: ReaderSpokenTextResolver.ChunkTimeline?)?
    /// The sentence last found for that chunk: kept while the narration is still inside it.
    private var anchoredSentence: NSRange?
    private var latestAudio: PlaybackAudioOutput.Position?
    private var audioObservedAt: TimeInterval = 0
    /// The last narrated passage, shown again while paused to mark where narration resumes.
    private var held: PDFSelection?
    private var searchSelection: PDFSelection?
    /// A scanned page has nothing to select: its narrated words are marked with temporary annotations.
    private struct ScanMark: Equatable {
        let page: PDFPage
        let bounds: [CGRect]
        let alpha: CGFloat
    }
    private static let scanMarkName = "narration-highlight"
    private var heldScan: ScanMark?
    private var shownScan: (mark: ScanMark, annotations: [PDFAnnotation])?
    private var scannedWords: (url: URL, pages: [Int: [PdfOcrPreparer.Word]])?
    private var searchScan: (page: PDFPage, range: NSRange)?
    private var checkedScans: Set<ScanPage> = []
    private var readingPositions = false

    private struct ScanPage: Hashable {
        let url: URL
        let number: Int
    }

    init(player: AudioPlayer, settings: AppSettings?, surface: Surface) {
        self.player = player
        self.settings = settings
        self.surface = surface
    }

    func observe() {
        observers.removeAll()
        player.narrationJumps.sink { [weak self] in
            self?.held = nil
            self?.heldScan = nil
            self?.latestAudio = nil
            self?.paint()
        }.store(in: &observers)
        player.playbackClock.audioOutput.$position.sink { [weak self] position in
            self?.latestAudio = position
            self?.audioObservedAt = ProcessInfo.processInfo.systemUptime
            self?.paint()
        }.store(in: &observers)
        player.transportContentUpdates.sink { [weak self] _ in self?.paint() }.store(in: &observers)
        player.speechOutput.$spokenWord.sink { [weak self] _ in self?.paint() }.store(in: &observers)
        Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.paint() }.store(in: &observers)
    }

    func stop() {
        observers.removeAll()
        forget()
        show(nil)
        showScan(nil)
    }

    /// A new document: the held passage belongs to the previous one.
    func forget() {
        held = nil
        heldScan = nil
        scannedWords = nil
        searchScan = nil
        latestAudio = nil
        timingIdentity = nil
        anchoredChunk = nil
        anchoredSentence = nil
    }

    /// A search result stays painted until narration paints over it.
    func showSearchResult(_ selection: PDFSelection) {
        searchSelection = selection
        searchScan = nil
        held = nil
        heldScan = nil
        showScan(nil)
        show(selection)
    }

    /// The same for a match that OCR read on an image page.
    func showSearchResult(_ range: NSRange, on page: PDFPage) {
        searchSelection = nil
        searchScan = (page, range)
        held = nil
        heldScan = nil
        paint()
    }

    /// A scanned page stored without word positions is read again, one at a time, in the background.
    private func addMissingPositions(to page: PDFPage) {
        guard !readingPositions, let document = page.document, let url = document.documentURL else { return }
        let key = ScanPage(url: url, number: document.index(for: page) + 1)
        guard !checkedScans.contains(key) else { return }
        checkedScans.insert(key)
        #if canImport(Vision)
        guard (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              PdfOcrPreparer.storedText(url)[key.number] != nil,
              PdfOcrPreparer.storedWords(url)[key.number] == nil else { return }
        readingPositions = true
        Task { [weak self] in
            let added = await PdfOcrPreparer.addVisionPositions(to: url, page: key.number)
            guard let self else { return }
            readingPositions = false
            guard added else { return }
            scannedWords = nil
            if !observers.isEmpty { paint() }
        }
        #endif
    }

    func paint() {
        if let page = surface.pdfView()?.currentPage { addMissingPositions(to: page) }
        if player.isSeeking || settings?.readerAudioTrackingEnabled != true { held = nil; heldScan = nil }
        guard let bookID = surface.bookID(), player.isPlaying, !player.isSeeking, player.isPlaybackForReaderBook(bookID),
              settings?.readerAudioTrackingEnabled == true, let map = surface.audioMap(),
              let view = surface.pdfView() else {
            paintPausedPassage(); return
        }
        let chapterIndex: Int
        let range: NSRange?
        var measuredWord = false
        /// Chapter offset being spoken, when the audio says it: picks the page of a passage that crosses pages.
        var spokenAt: Int?
        if player.isUsingSpeechFallback, let spoken = player.speechOutput.spokenWord,
           let index = spoken.chapterIndex, map.chapters.indices.contains(index) {
            chapterIndex = index
            measuredWord = true
            let text = map.chapters[index].text as NSString
            let occurrence = text.range(of: spoken.text)
            if occurrence.location != NSNotFound,
               text.range(of: spoken.text, range: NSRange(location: NSMaxRange(occurrence), length: text.length - NSMaxRange(occurrence))).location == NSNotFound,
               NSMaxRange(spoken.range) <= occurrence.length {
                range = NSRange(location: occurrence.location + spoken.range.location, length: spoken.range.length)
            } else { range = nil }
        } else if let latestAudio, map.chapters.indices.contains(latestAudio.chapterIndex),
                  ProcessInfo.processInfo.systemUptime - audioObservedAt < 0.8 {
            let position = ReaderAudioHighlightPresentation.projected(latestAudio,
                age: ProcessInfo.processInfo.systemUptime - audioObservedAt, rate: Double(player.rate.rawValue))
            chapterIndex = position.chapterIndex
            let text = map.chapters[chapterIndex].text
            if let measured = position.alignment?.spokenWord(at: position.itemSeconds),
               let word = ReaderSpokenTextResolver.word(measured.word, passage: measured.passage, chapterText: text,
                                                        renderedText: text),
               map.displayRange(chapter: chapterIndex, range: word) != nil {
                measuredWord = true
                range = word
            } else if let spoken = sentenceOfChunk(position, map: map) {
                // As in the EPUB reader, a streamed chunk without measured words marks its sentence.
                range = spoken.sentence
                spokenAt = spoken.location
            } else {
                // Only the chapter clock is left: an estimate of the sentence.
                range = approximateSentence(position, map: map)
            }
        } else { paintPausedPassage(); return }
        guard let range, let match = map.displayRange(chapter: chapterIndex, range: range, spokenAt: spokenAt),
              let page = view.document?.page(at: match.page) else {
            paintPausedPassage(); return
        }
        let alpha: CGFloat = measuredWord ? 0.65 : 0.2
        // Same rule as `pageTexts`: without a text layer the range points into the OCR text.
        let isScan = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !isScan, let selection = page.selection(for: match.range) {
            selection.color = Self.color(alpha: alpha)
            held = selection
            heldScan = nil
            searchScan = nil
            showScan(nil)
            show(selection)
        } else if let mark = scanMark(match.range, on: page, number: match.page + 1, alpha: alpha) {
            searchScan = nil
            held = nil
            heldScan = mark
            show(nil)
            showScan(mark)
        } else {
            if isScan { addMissingPositions(to: page) }
            paintPausedPassage()
        }
    }

    private func scanMark(_ range: NSRange, on page: PDFPage, number: Int, alpha: CGFloat) -> ScanMark? {
        guard let url = page.document?.documentURL else { return nil }
        if scannedWords?.url != url { scannedWords = (url, PdfOcrPreparer.storedWords(url)) }
        let bounds = (scannedWords?.pages[number] ?? [])
            .filter { NSIntersectionRange(NSRange(location: $0.start, length: $0.length), range).length > 0 }
            .map { $0.bounds(in: page.bounds(for: .cropBox), rotation: page.rotation) }
        return bounds.isEmpty ? nil : ScanMark(page: page, bounds: bounds, alpha: alpha)
    }

    /// The marks live only in the open document; the PDF file is never written.
    private func showScan(_ mark: ScanMark?) {
        guard shownScan?.mark != mark else { return }
        shownScan?.annotations.forEach { shownScan?.mark.page.removeAnnotation($0) }
        shownScan = mark.map { mark in
            (mark, mark.bounds.map { bounds in
                let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
                annotation.color = Self.color(alpha: mark.alpha)
                annotation.userName = Self.scanMarkName
                mark.page.addAnnotation(annotation)
                return annotation
            })
        }
    }

    /// Erases the narration paint, except for the passage where a paused narration will resume.
    private func paintPausedPassage() {
        let paused = surface.bookID().map { !player.isPlaying && player.isPlaybackForReaderBook($0) } ?? false
        let current = held.flatMap { selection in
            selection.pages.first?.document === surface.pdfView()?.document ? selection : nil
        }
        let scan = heldScan.flatMap { $0.page.document === surface.pdfView()?.document ? $0 : nil }
        let found = searchScan.flatMap { hit -> ScanMark? in
            guard let document = hit.page.document, document === surface.pdfView()?.document else { return nil }
            return scanMark(hit.range, on: hit.page, number: document.index(for: hit.page) + 1, alpha: 0.65)
        }
        showScan((paused ? scan : nil) ?? found)
        show((paused ? current : nil) ?? searchSelection)
    }

    private func show(_ selection: PDFSelection?) {
        guard let view = surface.pdfView() else { return }
        // Clearing an already clear page would redraw it ten times a second.
        if selection == nil, view.highlightedSelections?.isEmpty ?? true { return }
        view.highlightedSelections = selection.map { [$0] }
    }

    private static func color(alpha: CGFloat) -> PlatformColor {
        PlatformColor.systemYellow.withAlphaComponent(alpha)
    }

    #if os(iOS)
    private typealias PlatformColor = UIColor
    #else
    private typealias PlatformColor = NSColor
    #endif

    /// The sentence a narrated chunk is speaking and the chapter offset it has reached. The chunk's anchor says
    /// where in the chapter it starts and its own audio time how far it got, so the place does not depend on the
    /// chapter clock, which a listening started in the middle of a chapter counts from that start.
    private func sentenceOfChunk(_ position: PlaybackAudioOutput.Position,
                                 map: PDFReadingAudioMap) -> (sentence: NSRange, location: Int)? {
        guard let narrated = position.alignment?.narratedChunk(itemSeconds: position.itemSeconds,
                                                              itemDuration: position.itemDuration) else { return nil }
        let anchor = narrated.anchor
        let index = position.chapterIndex
        if anchoredChunk?.chapter != index || anchoredChunk?.anchor != anchor {
            let text = map.chapters[index].text
            anchoredChunk = (index, anchor, ReaderSpokenTextResolver.chunkTimeline(anchor, chapterText: text, renderedText: text))
            anchoredSentence = nil
        }
        guard let timeline = anchoredChunk?.timeline,
              let location = timeline.location(itemSeconds: narrated.seconds, itemDuration: narrated.duration)
        else { return nil }
        if let anchoredSentence, NSLocationInRange(location, anchoredSentence) { return (anchoredSentence, location) }
        // Sentence ranges are the chapter's own: another clock duration does not change them.
        if timingIdentity?.chapter != index { loadSentences(position, map: map) }
        anchoredSentence = sentenceRanges.values
            .filter { $0.location <= location && NSMaxRange($0) > timeline.range.location }
            .max { $0.location < $1.location }
        return (anchoredSentence ?? timeline.range, location)
    }

    private func loadSentences(_ position: PlaybackAudioOutput.Position, map: PDFReadingAudioMap) {
        let index = position.chapterIndex
        guard timingIdentity?.chapter != index || timingIdentity?.duration != position.duration else { return }
        let source = map.chapters[index]
        let chapter = EbookFulltext.Chapter(index: index + 1, name: source.name, text: source.text,
            html: nil, css: nil, charCount: source.text.count, segments: nil)
        sync.load(chapter: chapter, chapterDurationSeconds: position.duration)
        sentenceRanges = ReaderAudioHighlightPresentation.sentenceRanges(spans: sync.spans, in: source.text as NSString)
        timingIdentity = (index, position.duration)
    }

    private func approximateSentence(_ position: PlaybackAudioOutput.Position, map: PDFReadingAudioMap) -> NSRange? {
        loadSentences(position, map: map)
        let entry = sync.timing.first {
            if let id = position.sentenceID { return sync.readerSentenceID(forTimingID: $0.id) == sync.readerSentenceID(forTimingID: id) }
            return position.seconds * 1000 >= Double($0.startMs) && position.seconds * 1000 < Double($0.endMs)
        }
        return sync.readerSentenceID(forTimingID: entry?.id).flatMap { sentenceRanges[$0] }
    }
}
