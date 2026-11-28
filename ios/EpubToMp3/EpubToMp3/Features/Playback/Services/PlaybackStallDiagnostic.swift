import Foundation
import os

/// Text record of "the player says it is playing, but the position stopped".
/// One report per stall and one line when playback moves again. Callers must pass
/// facts without book text: no titles, file names or error descriptions.
@MainActor
final class PlaybackStallDiagnostic {
    struct Progress: Equatable {
        let item: ObjectIdentifier?
        let position: TimeInterval
    }

    let fileURL: URL
    private let threshold: TimeInterval
    private let maximumBytes: Int
    private var last: Progress?
    private var unchangedSince: TimeInterval = 0
    private var isReported = false
    private let log = Logger(subsystem: "epub2mp3", category: "PlaybackStall")

    init(fileURL: URL = PlaybackStallDiagnostic.defaultFileURL, threshold: TimeInterval = 15, maximumBytes: Int = 32_768) {
        self.fileURL = fileURL
        self.threshold = threshold
        self.maximumBytes = maximumBytes
    }

    nonisolated static var defaultFileURL: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/EpubToMp3/playback-stall.log")
    }

    /// `now` is a monotonic clock in seconds. `facts` is only evaluated for a report.
    func observe(wantsAudio: Bool, progress: Progress, now: TimeInterval, facts: () -> [String]) {
        guard wantsAudio, progress == last else {
            if isReported {
                append("\(wantsAudio ? "playback resumed" : "playback no longer wanted") after \(Int(now - unchangedSince)) s")
            }
            last = wantsAudio ? progress : nil
            unchangedSince = now
            isReported = false
            return
        }
        guard !isReported, now - unchangedSince >= threshold else { return }
        isReported = true
        let position = String(format: "%.2f", progress.position)
        append((["playback stalled for \(Int(now - unchangedSince)) s at position \(position)"] + facts())
            .joined(separator: "\n  "))
    }

    private func append(_ entry: String) {
        log.error("\(entry, privacy: .public)")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(entry)\n"
        var text = ((try? String(contentsOf: fileURL, encoding: .utf8)) ?? "") + line
        while text.utf8.count > maximumBytes, let end = text.firstIndex(of: "\n") {
            text.removeSubrange(...end)
        }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? text.write(to: fileURL, atomically: true, encoding: .utf8)
    }
}
