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
        latestAudio = nil
        timingIdentity = nil
    }

    /// A search result stays painted until narration paints over it.
    func showSearchResult(_ selection: PDFSelection) {
        searchSelection = selection
        held = nil
        heldScan = nil
        showScan(nil)
        show(selection)
    }

    func paint() {
        if player.isSeeking || settings?.readerAudioTrackingEnabled != true { held = nil; heldScan = nil }
        guard let bookID = surface.bookID(), player.isPlaying, !player.isSeeking, player.isPlaybackForReaderBook(bookID),
              settings?.readerAudioTrackingEnabled == true, let map = surface.audioMap(),
              let view = surface.pdfView() else {
            paintPausedPassage(); return
        }
        let chapterIndex: Int
        let range: NSRange?
        var measuredWord = false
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
            } else {
                // As in the EPUB reader, a word that cannot be located falls back to its sentence.
                range = approximateSentence(position, map: map)
            }
        } else { paintPausedPassage(); return }
        guard let range, let match = map.displayRange(chapter: chapterIndex, range: range),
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
            showScan(nil)
            show(selection)
        } else if let mark = scanMark(match.range, on: page, number: match.page + 1, alpha: alpha) {
            held = nil
            heldScan = mark
            show(nil)
            showScan(mark)
        } else {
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
        showScan(paused ? scan : nil)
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

    private func approximateSentence(_ position: PlaybackAudioOutput.Position, map: PDFReadingAudioMap) -> NSRange? {
        let index = position.chapterIndex
        if timingIdentity?.chapter != index || timingIdentity?.duration != position.duration {
            let source = map.chapters[index]
            let chapter = EbookFulltext.Chapter(index: index + 1, name: source.name, text: source.text,
                html: nil, css: nil, charCount: source.text.count, segments: nil)
            sync.load(chapter: chapter, chapterDurationSeconds: position.duration)
            sentenceRanges = ReaderAudioHighlightPresentation.sentenceRanges(spans: sync.spans, in: source.text as NSString)
            timingIdentity = (index, position.duration)
        }
        let entry = sync.timing.first {
            if let id = position.sentenceID { return sync.readerSentenceID(forTimingID: $0.id) == sync.readerSentenceID(forTimingID: id) }
            return position.seconds * 1000 >= Double($0.startMs) && position.seconds * 1000 < Double($0.endMs)
        }
        return sync.readerSentenceID(forTimingID: entry?.id).flatMap { sentenceRanges[$0] }
    }
}
