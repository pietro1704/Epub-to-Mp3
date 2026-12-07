import Foundation

/// converter-core's rewind when a book resumes after a pause (card RESUME-REWIND-AFTER-PAUSE), through
/// `converter_playback_resume_rewind_json_v1` and `converter_playback_resume_rewind_options_json_v1`.
/// Swift keeps no copy of the rule: when the converter library cannot answer, playback resumes where it
/// stopped and Settings show no choices.
///
/// The pause time of a book is the `updatedAt` of its resume marker: pausing writes the marker at once,
/// and while playing it is rewritten every few seconds, so after a relaunch it is when the book was last heard.
struct PlaybackResumeRewind {
    static let shortRewindKey = "playbackResumeRewindShortSeconds"
    static let longRewindKey = "playbackResumeRewindLongSeconds"

    /// The choices and defaults converter-core offers.
    struct Options: Decodable, Equatable {
        let options: [Int]
        let shortRewindSeconds: Int
        let longRewindSeconds: Int
        let shortPauseSeconds: Double
        let longPauseSeconds: Double

        static let unavailable = Options(options: [], shortRewindSeconds: 0, longRewindSeconds: 0,
                                         shortPauseSeconds: 0, longPauseSeconds: 0)
    }

    /// The JSON calls into converter-core.
    typealias Rewind = (Data) throws -> Data
    typealias OptionsCall = () throws -> Data

    /// The embedded converter-ffi, loaded once.
    private static let embeddedCalls: (rewind: Rewind, options: OptionsCall) = {
        let adapter = ConverterFFIAdapter()
        return ({ try adapter.playbackResumeRewindJSON(request: $0) }, { try adapter.playbackResumeRewindOptionsJSON() })
    }()
    static var embeddedRewind: Rewind { embeddedCalls.rewind }
    static var embeddedOptions: OptionsCall { embeddedCalls.options }

    /// The embedded choices, read once.
    static let embedded: Options = options(call: embeddedOptions)

    static func options(call: OptionsCall) -> Options {
        do {
            return try JSONDecoder().decode(Options.self, from: call())
        } catch {
            NSLog("Resume rewind options unavailable: %@", error.localizedDescription)
            return .unavailable
        }
    }

    /// Seconds to step back, inside the current chapter, when the book paused at `pausedAt` resumes at
    /// `positionSeconds`. `alreadyRewoundSeconds` is what the saved position already stepped back.
    static func seconds(
        pausedAt: Date?, now: Date = Date(), positionSeconds: TimeInterval,
        alreadyRewoundSeconds: TimeInterval = 0, defaults: UserDefaults = .standard,
        call: Rewind = embeddedRewind
    ) -> TimeInterval {
        struct Request: Encodable {
            let pausedAtMs: Double?
            let nowMs: Double
            let positionSeconds: Double
            let shortRewindSeconds: Double?
            let longRewindSeconds: Double?
            let alreadyRewoundSeconds: Double
        }
        struct Response: Decodable { let rewindSeconds: Double }
        guard let pausedAt else { return 0 }
        func millis(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }
        let request = Request(
            pausedAtMs: millis(pausedAt), nowMs: millis(now), positionSeconds: positionSeconds,
            shortRewindSeconds: (defaults.object(forKey: shortRewindKey) as? NSNumber)?.doubleValue,
            longRewindSeconds: (defaults.object(forKey: longRewindKey) as? NSNumber)?.doubleValue,
            alreadyRewoundSeconds: alreadyRewoundSeconds)
        do {
            return try JSONDecoder().decode(Response.self, from: call(JSONEncoder().encode(request))).rewindSeconds
        } catch {
            NSLog("Resume rewind unavailable: %@", error.localizedDescription)
            return 0
        }
    }

    /// The label of a choice: Off for 0, otherwise its seconds.
    static func label(seconds: Int) -> String {
        seconds == 0 ? L10n.string("settings.resumeRewindOff") : L10n.string("settings.seconds", seconds)
    }
}
