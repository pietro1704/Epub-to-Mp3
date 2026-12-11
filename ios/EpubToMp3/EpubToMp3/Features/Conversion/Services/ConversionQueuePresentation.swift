import Foundation

/// What a row of the conversion history says, shared by iOS and macOS.
enum ConversionQueuePresentation {
    static func symbol(for state: ConversionQueueStore.State) -> String {
        switch state {
        case .queued: return "clock"
        case .paused: return "pause.circle"
        case .running: return "waveform"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        }
    }

    static func pauseAction(for state: ConversionQueueStore.State) -> String? {
        switch state {
        case .queued, .running: return "pause"
        case .paused: return "resume"
        case .completed, .cancelled, .failed: return nil
        }
    }

    @MainActor
    static func detail(for entry: ConversionQueueStore.Entry) -> String {
        switch entry.state {
        case .queued: return L10n.string("convert.queue.waiting")
        case .paused: return L10n.string("convert.queue.paused")
        case .running: return L10n.string("convert.queue.running", Int(min(99, max(0, entry.progress * 100))))
        case .completed: return L10n.string("convert.completed")
        case .failed:
            let reason = (entry.error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return reason.isEmpty ? L10n.string("convert.queue.failed") : reason
        case .cancelled: return L10n.string("convert.cancelled")
        }
    }
}
