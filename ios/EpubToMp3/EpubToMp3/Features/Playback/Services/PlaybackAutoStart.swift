import Foundation
#if os(iOS)
import UIKit
#endif

/// Starts a reopened book by itself (AUTO-RESUME-PLAYBACK-ON-OPEN-20261209): when the app opens and the last
/// book was stopped mid-way, playback continues from the place `PlaybackRelaunchRestoration` restored. The setting
/// "Resume playback when the app opens" is on by default (`AppSettings.resumePlaybackOnOpen`).
///
/// converter-core owns the rule (`playback_auto_start::decide`, through `converter_playback_auto_start_json_v1`) and
/// Swift keeps no copy of it: when the library cannot answer, nothing starts. The core answers `wait` until the
/// player holds the restored chapter at the restored time, so a start never plays from 0 s or from another chapter.
///
/// Audio-session choice: restoring a queue never activates the session. Starting does (the normal non-mixable
/// `.playback` session), so an automatic start interrupts other apps' audio like a Play tap (decision 2026-12-10).
/// It still does not start while the app is not active (a background launch): the book then stays paused and one
/// Play continues from the same place.
enum PlaybackAutoStart {
    typealias Call = (Data) throws -> Data

    /// The environment of one auto-start; the defaults are the real app's.
    struct Gate {
        /// The stored setting; nil before the user chose.
        var enabled: Bool?
        var isForeground: @MainActor () -> Bool = PlaybackAutoStart.appIsForeground
        var canWaitForForeground: @MainActor () -> Bool = PlaybackAutoStart.appIsOpening
        var call: Call = PlaybackAutoStart.embeddedCall
        /// How long to wait for the restored seek to land: `maxPolls` looks, `pollNanoseconds` apart.
        var pollNanoseconds: UInt64 = 100_000_000
        var maxPolls = 100
    }

    struct Request: Encodable {
        let enabled: Bool?
        let coldOpen: Bool
        let saved: PlaybackResumeTarget.Saved?
        let firstChapterIndex: Int
        let lastChapterIndex: Int?
        let savedChapterSeconds: Double?
        let targetSeconds: Double
        let targetExact: Bool
        let loadedChapterIndex: Int?
        let currentSeconds: Double?
        let playing: Bool
        let pausedByUser: Bool
        let foreground: Bool
    }

    enum Action: String, Decodable { case start, wait, skip }

    struct Decision: Decodable, Equatable {
        let action: Action
        let reason: String
    }

    /// The embedded converter-ffi, loaded once.
    static let embeddedCall: Call = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.playbackAutoStartJSON(request: $0) }
    }()

    /// The setting before the user chose, from converter-core (on); a library that cannot answer reads as on, which
    /// only shows the switch: the start itself then waits for the same library.
    static var defaultEnabled: Bool {
        struct Options: Decodable { let defaultEnabled: Bool }
        guard let data = try? ConverterFFIAdapter.shared.playbackAutoStartOptionsJSON(),
              let options = try? JSONDecoder().decode(Options.self, from: data) else { return true }
        return options.defaultEnabled
    }

    static func decide(_ request: Request, call: Call = embeddedCall) -> Decision? {
        do {
            return try JSONDecoder().decode(Decision.self, from: call(JSONEncoder().encode(request)))
        } catch {
            NSLog("Playback auto-start unavailable: %@", error.localizedDescription)
            return nil
        }
    }

    @MainActor static func appIsForeground() -> Bool {
        #if os(iOS)
        return UIApplication.shared.applicationState == .active
        #else
        return true
        #endif
    }

    @MainActor static func appIsOpening() -> Bool {
        #if os(iOS)
        return UIApplication.shared.applicationState == .inactive
        #else
        return false
        #endif
    }

    /// After the rebuilt queue of `jobID` was loaded paused, plays it once the restored seek landed. Gives up when
    /// the core says skip, when the listener or another start took over (another job, playing, a listening start),
    /// or when the seek never lands.
    @MainActor
    static func startWhenRestored(
        player: AudioPlayer, jobID: String, saved: PlaybackResumeTarget.Saved?, target: PlaybackResumeTarget.Target,
        chapters: [JobSnapshot.Chapter], gate: Gate, isListeningActive: @escaping @MainActor () -> Bool
    ) {
        guard let saved, chapters.indices.contains(target.queueIndex) else { return }
        let generation = player.remotePlaybackGeneration
        Task { @MainActor in
            for _ in 0..<gate.maxPolls {
                guard !Task.isCancelled, player.remotePlaybackGeneration == generation,
                      player.snapshot?.jobId == jobID, !isListeningActive() else { return }
                let foreground = gate.isForeground()
                if !foreground, gate.canWaitForForeground() {
                    try? await Task.sleep(nanoseconds: gate.pollNanoseconds)
                    continue
                }
                let queue = player.snapshot?.playableChapters ?? []
                let loaded = queue.indices.contains(player.currentChapterIndex)
                    ? queue[player.currentChapterIndex].index : nil
                let request = Request(
                    enabled: gate.enabled, coldOpen: true, saved: saved,
                    firstChapterIndex: chapters.first?.index ?? 0, lastChapterIndex: chapters.last?.index,
                    savedChapterSeconds: chapters.first { $0.index == saved.chapterIndex }?.durationSeconds,
                    targetSeconds: target.positionSeconds, targetExact: target.exact,
                    loadedChapterIndex: loaded, currentSeconds: player.playbackClock.positionSeconds,
                    playing: player.isPlaying,
                    pausedByUser: player.hasPausedPlaybackToResume, foreground: foreground)
                guard let decision = decide(request, call: gate.call) else { return }
                switch decision.action {
                case .start:
                    player.resume()
                    return
                case .skip:
                    NSLog("Playback auto-start skipped: %@", decision.reason)
                    return
                case .wait:
                    try? await Task.sleep(nanoseconds: gate.pollNanoseconds)
                }
            }
        }
    }
}
