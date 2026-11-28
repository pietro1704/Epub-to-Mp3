import AVFoundation

/// State lines for `PlaybackStallDiagnostic`. Only states and numbers.
enum PlaybackStallFacts {
    @MainActor
    static func player(_ player: AVQueuePlayer?) -> [String] {
        guard let player else { return ["player=none", "item=none"] }
        let control = switch player.timeControlStatus {
        case .paused: "paused"
        case .waitingToPlayAtSpecifiedRate: "waiting"
        case .playing: "playing"
        @unknown default: "unknown"
        }
        let line = "player=\(control) waitingReason=\(player.reasonForWaitingToPlay?.rawValue ?? "none") "
            + "rate=\(player.rate) volume=\(player.volume) muted=\(player.isMuted) "
            + "queue=\(player.items().count) error=\(code(player.error))"
        guard let item = player.currentItem else { return [line, "item=none"] }
        let time = item.currentTime().seconds
        let duration = item.duration.seconds
        let loaded = item.loadedTimeRanges.map { $0.timeRangeValue.end.seconds }.max() ?? 0
        let ended = duration.isFinite && duration > 0 && time >= duration - 0.1
        let status = switch item.status {
        case .unknown: "unknown"
        case .readyToPlay: "ready"
        case .failed: "failed"
        @unknown default: "unrecognized"
        }
        return [line,
            "item=\(status) time=\(time) duration=\(duration) reachedEnd=\(ended) error=\(code(item.error))",
            "buffer empty=\(item.isPlaybackBufferEmpty) full=\(item.isPlaybackBufferFull) "
                + "likelyToKeepUp=\(item.isPlaybackLikelyToKeepUp) loadedUntil=\(loaded)"]
    }

    static func job(_ snapshot: JobSnapshot?, isConverting: Bool) -> [String] {
        guard let snapshot else { return ["job=none converting=\(isConverting)"] }
        let chapters = snapshot.chapterProgress ?? []
        return ["job=\(snapshot.state) converting=\(isConverting) progress=\(snapshot.progressPercent ?? -1) "
            + "chaptersReady=\(chapters.filter(\.isCompleted).count)/\(chapters.count)"]
    }

    private static func code(_ error: Error?) -> String {
        guard let error = error as NSError? else { return "none" }
        return "\(error.domain)(\(error.code))"
    }
}
