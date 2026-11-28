import Foundation

/// Text record of "the player says it is playing, but the position stopped".
@MainActor
final class PlaybackStallDiagnostic {
    struct Progress: Equatable {
        let item: ObjectIdentifier?
        let position: TimeInterval
    }

    let fileURL: URL

    init(fileURL: URL = PlaybackStallDiagnostic.defaultFileURL, threshold: TimeInterval = 15, maximumBytes: Int = 32_768) {
        self.fileURL = fileURL
    }

    nonisolated static var defaultFileURL: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/EpubToMp3/playback-stall.log")
    }

    func observe(wantsAudio: Bool, progress: Progress, now: TimeInterval, facts: () -> [String]) {}
}
