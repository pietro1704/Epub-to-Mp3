import Foundation

/// What the recommended-voice download alert shows for one Rust install event:
/// a bar fraction and a one-line status with percentage, speed and time left.
/// Speed and ETA are measured by `converter-core`; this only formats them.
struct ModelDownloadProgressPresentation: Equatable {
    let fraction: Float
    let status: String

    init(event: SpeechModelInstallEvent?) {
        guard let event, event.bytesTotal > 0 else {
            fraction = 0
            status = L10n.string("tts.missingVoice.progress.preparing")
            return
        }
        let value = min(1, max(0, Double(event.bytesCompleted) / Double(event.bytesTotal)))
        fraction = Float(value)
        let percent = Int(value * 100)
        guard event.stage == .downloading, let speed = event.bytesPerSecond, speed > 0,
              let eta = event.etaSeconds, eta.isFinite, eta >= 0 else {
            status = event.stage == .downloading
                ? L10n.string("tts.missingVoice.progress.measuring", percent)
                : L10n.string("settings.modelInstall.verifying")
            return
        }
        let rate = ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file)
        status = String(format: L10n.string("tts.missingVoice.progress"), percent, rate, Self.duration(eta))
    }

    static func duration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : seconds >= 60 ? [.minute, .second] : [.second]
        return formatter.string(from: max(1, seconds.rounded(.up))) ?? ""
    }
}
