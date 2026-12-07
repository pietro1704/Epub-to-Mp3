import Foundation

/// Elapsed and remaining time labels of the full player, shared by the iPhone and macOS players.
enum PlaybackClockLabels {
    static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }

    static func elapsed(seconds: TimeInterval, isApproximate: Bool) -> String {
        (isApproximate ? "≈ " : "") + format(seconds)
    }

    /// Remaining time at the current rate; an estimated chapter length is marked with "≈".
    static func remaining(duration: TimeInterval, position: TimeInterval, rate: Double,
                          isEstimated: Bool) -> String {
        guard duration > 0 else { return "—" }
        let timeline = ChapterPlaybackTimeline(estimate: isEstimated ? duration : nil,
                                               confirmed: isEstimated ? nil : duration)
        return (isEstimated ? "≈ −" : "−") + format(timeline.remaining(position: position, rate: rate))
    }
}
