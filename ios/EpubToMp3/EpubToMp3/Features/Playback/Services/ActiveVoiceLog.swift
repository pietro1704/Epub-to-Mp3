import Foundation
import os.log

/// One shared (iPhone, iPad, Mac) Info line saying which engine/voice a job narrates with. The decision itself is
/// Rust's (the snapshot's `engine`/`voice` are what converter-core actually used); this only records it, once per
/// change, so a log reader can see an unexpected voice or fallback without guessing.
struct ActiveVoiceLog {
    private static let log = Logger(subsystem: "epub2mp3", category: "Voice")
    private var last: String?

    /// The line for a snapshot, or nil when nothing about the voice is known yet.
    static func line(jobId: String, engine: String?, voice: String?, language: String?, speechFallback: Bool) -> String? {
        guard engine != nil || voice != nil else { return nil }
        return "[voice] job=\(jobId) engine=\(engine ?? "-") voice=\(voice ?? "-") language=\(language ?? "-") "
            + "systemFallback=\(speechFallback)"
    }

    /// Logs the line only when it differs from the previous one; returns whether it was logged.
    @discardableResult
    mutating func record(snapshot: JobSnapshot, speechFallback: Bool) -> Bool {
        guard let line = Self.line(jobId: snapshot.jobId, engine: snapshot.engine, voice: snapshot.voice,
                                   language: snapshot.language, speechFallback: speechFallback),
              line != last else { return false }
        last = line
        Self.log.info("\(line, privacy: .public)")
        return true
    }
}
