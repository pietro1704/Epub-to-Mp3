#if os(macOS)
import Foundation

/// What a Contents row shows for its chapter audio, matching the iPhone 16e Contents list.
@MainActor
struct MacChapterAudioRowState: Equatable {
    let statusText: String
    let symbol: String
    let isButtonEnabled: Bool
    let isButtonHidden: Bool

    init(isDownloaded: Bool, artifact: LocalAudioArtifactStore.ArtifactState?, hasDownloads: Bool,
         isChapterRow: Bool, charCount: Int? = nil) {
        // Same order and wording as the iPhone rows: size first, then the audio state.
        func withSize(_ audio: String) -> String {
            [charCount.map { L10n.string("toc.charsCount", $0) }, audio.isEmpty ? nil : audio]
                .compactMap { $0 }.joined(separator: " · ")
        }
        guard hasDownloads else {
            statusText = withSize(isChapterRow ? L10n.string("toc.textOnly") : "")
            symbol = "arrow.down.circle"
            isButtonEnabled = false
            isButtonHidden = true
            return
        }
        isButtonHidden = false
        let row = ChapterDownloadRow(downloaded: isDownloaded, artifact: artifact)
        statusText = withSize(row.statusText ?? "")
        isButtonEnabled = !row.isWorking
        symbol = row.symbol
    }
}
#endif
