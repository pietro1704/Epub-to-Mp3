import Foundation

/// Where a rebuilt playback queue opens after a relaunch (RESUME-EXACT-POSITION-ON-REOPEN), through
/// `converter_playback_resume_restore_target_json_v1`. converter-core owns the rule
/// (`playback_resume::restore_target`) and Swift keeps no copy of it: when the converter library cannot
/// answer, no queue is restored, which is always safer than opening another chapter or another time.
enum PlaybackResumeTarget {
    typealias Call = (Data) throws -> Data

    /// Where the listener stopped: the book's own chapter number and the time on that chapter's audio.
    struct Saved: Encodable, Equatable {
        let chapterIndex: Int
        let positionSeconds: Double
        /// Where that audio starts in the chapter text (0 for a whole chapter).
        let textOffset: Int
        /// True when the time was an estimate.
        let estimated: Bool
    }

    /// One chapter of the rebuilt queue, in queue order.
    struct Queued: Encodable, Equatable {
        let chapterIndex: Int
        let textOffset: Int
    }

    struct Target: Decodable, Equatable {
        let queueIndex: Int
        let positionSeconds: Double
        /// True when `positionSeconds` is the saved time, measured on this queue's own audio.
        let exact: Bool
    }

    /// The embedded converter-ffi, loaded once.
    static let embeddedCall: Call = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.playbackResumeRestoreTargetJSON(request: $0) }
    }()

    /// The queue position and time to open at, or nil when the queue must not be loaded.
    static func target(saved: Saved?, readerChapterIndex: Int?, queue: [Queued],
                       call: Call = embeddedCall) -> Target? {
        struct Request: Encodable {
            let saved: Saved?
            let readerChapterIndex: Int?
            let queue: [Queued]
        }
        let known = saved.map {
            Saved(chapterIndex: $0.chapterIndex, positionSeconds: $0.positionSeconds.isFinite ? $0.positionSeconds : 0,
                  textOffset: $0.textOffset, estimated: $0.estimated || !$0.positionSeconds.isFinite)
        }
        do {
            let reply = try call(JSONEncoder().encode(
                Request(saved: known, readerChapterIndex: readerChapterIndex, queue: queue)))
            // `null`: the chapter that was heard has no audio in this queue.
            if String(decoding: reply, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "null" {
                return nil
            }
            return try JSONDecoder().decode(Target.self, from: reply)
        } catch {
            NSLog("Playback restore target unavailable: %@", error.localizedDescription)
            return nil
        }
    }
}
