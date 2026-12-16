import Foundation

/// converter-core's rewind when a book resumes after a pause (cards RESUME-REWIND-AFTER-PAUSE and
/// RESUME-REWIND-PER-BOOK), through `converter_playback_resume_rewind_json_v1` and
/// `converter_playback_resume_rewind_options_json_v1`. Swift keeps no copy of the rule: when the converter library
/// cannot answer, playback resumes where it stopped and Settings show no choices.
///
/// The pause time of a book is the `heardAt` of its resume marker: pausing writes the marker at once,
/// and while playing it is rewritten every few seconds, so after a relaunch it is when the book was last heard.
/// Each pause length has an app-wide setting and an optional per-book one (`BookResumeRewindOverrides`);
/// converter-core picks the book's value, else the app-wide one, else its default.
struct PlaybackResumeRewind {
    /// The pause lengths that have their own rewind: under 5 minutes, from 5 minutes, from 1 day.
    enum Length: String, CaseIterable {
        case micro, short, long

        /// The app-wide setting's `UserDefaults` key.
        var defaultsKey: String {
            switch self {
            case .micro: return "playbackResumeRewindMicroSeconds"
            case .short: return "playbackResumeRewindShortSeconds"
            case .long: return "playbackResumeRewindLongSeconds"
            }
        }

        /// The setting's title, also its accessibility identifier.
        var titleKey: String {
            switch self {
            case .micro: return "settings.resumeRewindMicro"
            case .short: return "settings.resumeRewindShort"
            case .long: return "settings.resumeRewindLong"
            }
        }

        var symbol: String {
            switch self {
            case .micro: return "arrow.uturn.backward"
            case .short: return "arrow.counterclockwise"
            case .long: return "clock.arrow.circlepath"
            }
        }
    }

    static let microRewindKey = Length.micro.defaultsKey
    static let shortRewindKey = Length.short.defaultsKey
    static let longRewindKey = Length.long.defaultsKey

    /// The choices and defaults converter-core offers.
    struct Options: Decodable, Equatable {
        let options: [Int]
        let shortRewindSeconds: Int
        let longRewindSeconds: Int
        let shortPauseSeconds: Double
        let longPauseSeconds: Double
        let microOptions: [Int]
        let microRewindSeconds: Int

        static let unavailable = Options(options: [], shortRewindSeconds: 0, longRewindSeconds: 0,
                                         shortPauseSeconds: 0, longPauseSeconds: 0, microOptions: [],
                                         microRewindSeconds: 0)

        /// The choices for `length`.
        func choices(_ length: Length) -> [Int] { length == .micro ? microOptions : options }

        /// converter-core's default for `length`.
        func defaultSeconds(_ length: Length) -> Int {
            switch length {
            case .micro: return microRewindSeconds
            case .short: return shortRewindSeconds
            case .long: return longRewindSeconds
            }
        }
    }

    /// The JSON calls into converter-core.
    typealias Rewind = (Data) throws -> Data
    typealias OptionsCall = () throws -> Data

    /// The embedded converter-ffi, loaded once.
    private static let embeddedCalls: (rewind: Rewind, options: OptionsCall) = {
        let adapter = ConverterFFIAdapter.shared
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
    /// `positionSeconds`. `savedPositionSeconds` is the place saved at the pause;
    /// `alreadyRewoundSeconds` is what the saved position already stepped back;
    /// `movedAfterPause` is true when a save recorded the listener picking another place while paused.
    /// `bookID` selects the book's own choices, when it has them.
    static func seconds(
        pausedAt: Date?, now: Date = Date(), positionSeconds: TimeInterval, savedPositionSeconds: TimeInterval? = nil,
        alreadyRewoundSeconds: TimeInterval = 0, movedAfterPause: Bool = false, bookID: String? = nil,
        defaults: UserDefaults = .standard, call: Rewind = embeddedRewind
    ) -> TimeInterval {
        struct Request: Encodable {
            let pausedAtMs: Double?
            let nowMs: Double
            let positionSeconds: Double
            let savedPositionSeconds: Double?
            let microRewindSeconds: Double?
            let shortRewindSeconds: Double?
            let longRewindSeconds: Double?
            let bookMicroRewindSeconds: Double?
            let bookShortRewindSeconds: Double?
            let bookLongRewindSeconds: Double?
            let alreadyRewoundSeconds: Double
            let movedAfterPause: Bool
        }
        struct Response: Decodable { let rewindSeconds: Double }
        guard let pausedAt else { return 0 }
        func millis(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }
        func global(_ length: Length) -> Double? { (defaults.object(forKey: length.defaultsKey) as? NSNumber)?.doubleValue }
        let book = BookResumeRewindOverrides(defaults: defaults)
        func own(_ length: Length) -> Double? { bookID.flatMap { book.seconds(length, bookID: $0) }.map(Double.init) }
        let request = Request(
            pausedAtMs: millis(pausedAt), nowMs: millis(now), positionSeconds: positionSeconds,
            savedPositionSeconds: savedPositionSeconds,
            microRewindSeconds: global(.micro), shortRewindSeconds: global(.short), longRewindSeconds: global(.long),
            bookMicroRewindSeconds: own(.micro), bookShortRewindSeconds: own(.short), bookLongRewindSeconds: own(.long),
            alreadyRewoundSeconds: alreadyRewoundSeconds, movedAfterPause: movedAfterPause)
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
