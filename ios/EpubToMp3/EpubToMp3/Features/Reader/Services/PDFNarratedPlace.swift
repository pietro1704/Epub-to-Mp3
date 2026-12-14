import Foundation
import PDFKit

/// Where a PDF reader (iOS and Mac) places the narration for pairing and following.
///
/// A whole chapter file is placed by its clock when the audio reports nothing better. A streamed listening is
/// not: its clock counts from where the listening was started, so an estimate from it names a page near the
/// start of the chapter. There, only what the audio itself reports counts (a measured word, the chunk's
/// anchor, the system voice's word), and the last such place holds between chunks and while audio is awaited.
@MainActor
final class PDFNarratedPlace {
    typealias Place = (page: Int, character: Int)

    private var heard: (jobID: String?, place: Place)?

    /// The user moved the narration or another document is shown: the last heard place is no longer the narration's.
    func forget() { heard = nil }

    /// Nil while the place is unknown.
    func resolve(player: AudioPlayer, map: PDFReadingAudioMap) -> Place? {
        let jobID = player.snapshot?.jobId
        if let heard, heard.jobID != jobID { self.heard = nil }
        guard let location = ReaderPlaybackLocation(player: player) else { return heard?.place }
        let index = location.chapterIndex
        guard map.chapters.indices.contains(index) else { return nil }
        let text = map.chapters[index].text
        if let offset = location.confirmedCharacterOffset(chapterText: text, renderedText: text) {
            let place = map.displayLocation(chapter: index, character: offset)
            heard = place.map { (jobID, $0) }
            return place
        }
        guard location.playsWholeChapterFile else { return heard?.place }
        heard = nil
        return map.displayLocation(chapter: index,
                                   character: location.characterOffset(chapterText: text, renderedText: text))
    }
}

/// The narrated line of a continuously scrolling PDF. A page there is taller than the window, so a visible page
/// does not mean the narration is on screen: pairing and following go by the line, as the EPUB reader does.
@MainActor
struct PDFNarratedLine {
    /// Tells one line from another, so following knows whether the narration or the viewport moved.
    let id: Int
    let isOnScreen: Bool
    /// Scrolling here puts the line at the top of the window.
    let destination: PDFDestination

    /// Nil outside continuous scrolling, and on a page without selectable text.
    init?(_ place: PDFNarratedPlace.Place, in view: PDFView) {
        guard view.displayMode == .singlePageContinuous, let page = view.document?.page(at: place.page),
              let text = page.string as NSString?, place.character >= 0, place.character < text.length,
              let selection = page.selection(for: text.rangeOfComposedCharacterSequence(at: place.character))
        else { return nil }
        let bounds = selection.bounds(for: page)
        guard !bounds.isEmpty else { return nil }
        let shown = view.convert(bounds, from: page)
        id = place.page * 1_000_000 + Int(bounds.midY.rounded())
        isOnScreen = shown.minY >= view.bounds.minY - 1 && shown.maxY <= view.bounds.maxY + 1
        destination = PDFDestination(page: page, at: CGPoint(x: bounds.minX, y: bounds.maxY))
    }
}
