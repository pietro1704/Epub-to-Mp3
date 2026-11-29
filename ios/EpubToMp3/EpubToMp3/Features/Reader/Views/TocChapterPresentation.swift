import Foundation

@MainActor
enum TocChapterPresentation {
    /// The active audio chapter is the listener's immediate context. When
    /// audio has not selected a chapter yet, preserve the reader's location.
    static func initialFocusChapterIndex(
        currentChapterIndex: Int,
        readingChapterIndex: Int?
    ) -> Int? {
        currentChapterIndex >= 0 ? currentChapterIndex : readingChapterIndex
    }

    static func artifactStatusText(for state: LocalAudioArtifactStore.ArtifactState?) -> String? {
        switch state {
        case .generating:
            return L10n.string("toc.audioPreparing")
        case .waitingForWiFi:
            return L10n.string("toc.waitingForWiFi")
        case .failed:
            return L10n.string("player.downloadFailed")
        case .pending, .available, .none:
            return nil
        }
    }

}
