import Foundation

public enum ConversionActivityPhase: String, Codable, Hashable, Sendable {
    /// `paused`: the system ended the process mid-conversion; it resumes by itself, nothing was cancelled.
    case preparing, converting, paused, cancelling, completed, cancelled, failed

    public var localizationKey: String { "liveActivity.\(rawValue)" }
    public var isTerminal: Bool { self == .completed || self == .cancelled || self == .failed }
}

/// Shared wire payload. Optional additions preserve activities created by earlier versions.
public struct ConversionActivityProgress: Codable, Hashable, Sendable {
    public var chaptersDone: Int
    public var chaptersTotal: Int
    public var currentChapterName: String?
    public var progressPercent: Double?
    public var phase: ConversionActivityPhase?
    public var bookTitle: String?
    /// When Rust expects the conversion to end. A date, not a duration, so the system counts down
    /// (`Text(timerInterval:)`) without any update from the app, which may be suspended.
    public var estimatedEnd: Date?

    public init(chaptersDone: Int, chaptersTotal: Int, currentChapterName: String? = nil,
                progressPercent: Double? = nil, phase: ConversionActivityPhase = .converting,
                bookTitle: String? = nil, estimatedEnd: Date? = nil) {
        self.chaptersDone = max(0, chaptersDone)
        self.chaptersTotal = max(0, chaptersTotal)
        self.currentChapterName = currentChapterName
        self.progressPercent = progressPercent
        self.phase = phase
        self.bookTitle = bookTitle
        self.estimatedEnd = estimatedEnd
    }

    public var progressFraction: Double {
        if phase == .completed { return 1 }
        if let progressPercent, progressPercent.isFinite { return min(1, max(0, progressPercent / 100)) }
        guard chaptersTotal > 0 else { return 0 }
        return min(1, max(0, Double(chaptersDone) / Double(chaptersTotal)))
    }

    /// Whole percent for display: floored, and never 100 before the conversion has completed.
    public var percentValue: Int {
        if phase == .completed { return 100 }
        return min(99, Int((progressFraction * 100 + 1e-6).rounded(.down)))
    }

    /// Seconds left according to `estimatedEnd`; nil when unknown, passed or the conversion is over.
    public func remaining(at now: Date) -> TimeInterval? {
        guard let estimatedEnd, !(phase?.isTerminal ?? false) else { return nil }
        let left = estimatedEnd.timeIntervalSince(now)
        return left > 0 ? left : nil
    }

    /// Rust's `eta_seconds` (render progress) as an absolute end date.
    public static func estimatedEnd(etaSeconds: Double?, now: Date) -> Date? {
        guard let etaSeconds, etaSeconds.isFinite, etaSeconds > 0, etaSeconds < 365 * 86_400 else { return nil }
        return now.addingTimeInterval(etaSeconds)
    }

    /// ActivityKit has an update budget: publish a phase change at once, otherwise only a changed whole percent
    /// or an ETA that moved by more than a minute, and never more often than every five seconds.
    public func shouldPublish(after previous: ConversionActivityProgress, secondsSinceLast: TimeInterval) -> Bool {
        if phase != previous.phase { return true }
        guard secondsSinceLast >= 5 else { return false }
        if percentValue != previous.percentValue || chaptersDone != previous.chaptersDone { return true }
        switch (estimatedEnd, previous.estimatedEnd) {
        case let (end?, old?): return abs(end.timeIntervalSince(old)) > 60
        case (nil, nil): return false
        default: return true
        }
    }

    public var statusLabel: String {
        guard chaptersTotal > 0 else {
            return progressPercent?.isFinite == true ? "\(Int(progressFraction * 100))%" : "…"
        }
        return "\(min(max(0, chaptersDone), chaptersTotal)) / \(chaptersTotal)"
    }

    public var statusLocalizationKey: String { (phase ?? .converting).localizationKey }
}

#if canImport(ActivityKit) && os(iOS)
import ActivityKit

@available(iOS 16.1, *)
public struct ConversionActivityAttributes: ActivityAttributes {
    public typealias ContentState = ConversionActivityProgress

    public let bookTitle: String
    public let bookId: String
    public let jobID: String?

    public init(bookTitle: String, bookId: String, jobID: String? = nil) {
        self.bookTitle = bookTitle
        self.bookId = bookId
        self.jobID = jobID
    }
}
#endif
