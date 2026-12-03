import Foundation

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
