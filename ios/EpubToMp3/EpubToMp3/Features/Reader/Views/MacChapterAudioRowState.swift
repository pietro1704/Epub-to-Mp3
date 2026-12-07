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
         isChapterRow: Bool) {
        guard hasDownloads else {
            statusText = isChapterRow ? L10n.string("toc.textOnly") : ""
            symbol = "arrow.down.circle"
            isButtonEnabled = false
            isButtonHidden = true
            return
        }
        isButtonHidden = false
        let state = isDownloaded ? nil : artifact
        statusText = isDownloaded ? L10n.string("toc.downloaded")
            : (TocChapterPresentation.artifactStatusText(for: state) ?? "")
        isButtonEnabled = state != .generating && state != .waitingForWiFi
        switch state {
        case .generating: symbol = "arrow.triangle.2.circlepath.circle"
        case .waitingForWiFi: symbol = "wifi"
        case .failed: symbol = "arrow.clockwise.circle"
        default: symbol = isDownloaded ? "checkmark.circle.fill" : "arrow.down.circle"
        }
    }
}
#endif
