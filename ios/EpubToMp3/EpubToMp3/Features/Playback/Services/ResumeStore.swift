import Foundation

/// Pure-logic store for "where did I leave off" markers, keyed by
/// `(jobId, chapterIndex)`. Backed by `UserDefaults` so it survives
/// relaunches without dragging in CoreData/SwiftData for what is
/// fundamentally a tiny dictionary.
///
/// This type intentionally has no AVFoundation or UI framework imports — that
/// keeps it covered by the headless `swift build` + XCTest suite.
struct ResumeMarker: Codable, Equatable {
    let jobId: String
    let chapterIndex: Int
    let positionSeconds: Double
    let wasPlaying: Bool
    let updatedAt: Date
    /// When this book was last heard: a playing save or the pause that ended playback. Saves while paused
    /// (backgrounding, closing the reader, a seek) keep it, so it is the pause time the resume rewind measures.
    let heardAt: Date
    /// How far `positionSeconds` already stepped back from where the book was heard (a position saved while
    /// playing resumes `playingRewindSeconds` earlier). Paused saves at the same place keep it, so the resume
    /// rewind after a relaunch only adds the rest (RESUME-REWIND-PER-BOOK).
    let rewoundSeconds: Double
    /// True once the listener picked another place while the book was paused: a micro pause then plays from it.
    let movedAfterPause: Bool
    /// Where the heard audio starts in the chapter text, in Unicode scalars (0 for a whole chapter). Kept by the
    /// per-book marker, which a relaunch maps onto the rebuilt queue (RESUME-EXACT-POSITION-ON-REOPEN).
    let audioTextOffset: Int
    /// True when `positionSeconds` is an estimate: a streamed listening that started inside the chapter.
    let estimatedTime: Bool

    /// A position saved while playing resumes this many seconds earlier.
    static let playingRewindSeconds: Double = 15

    init(jobId: String, chapterIndex: Int, positionSeconds: Double, wasPlaying: Bool = false, updatedAt: Date,
         heardAt: Date? = nil, rewoundSeconds: Double? = nil, movedAfterPause: Bool = false,
         audioTextOffset: Int = 0, estimatedTime: Bool = false) {
        self.jobId = jobId
        self.chapterIndex = chapterIndex
        self.positionSeconds = positionSeconds
        self.wasPlaying = wasPlaying
        self.updatedAt = updatedAt
        self.heardAt = heardAt ?? updatedAt
        self.rewoundSeconds = rewoundSeconds ?? (wasPlaying ? Self.playingRewindSeconds : 0)
        self.movedAfterPause = movedAfterPause
        self.audioTextOffset = audioTextOffset
        self.estimatedTime = estimatedTime
    }

    enum CodingKeys: String, CodingKey {
        case jobId, chapterIndex, positionSeconds, wasPlaying, updatedAt, heardAt, rewoundSeconds, movedAfterPause
        case audioTextOffset, estimatedTime
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.jobId = try c.decode(String.self, forKey: .jobId)
        self.chapterIndex = try c.decode(Int.self, forKey: .chapterIndex)
        self.positionSeconds = try c.decode(Double.self, forKey: .positionSeconds)
        self.wasPlaying = try c.decodeIfPresent(Bool.self, forKey: .wasPlaying) ?? false
        self.updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        self.heardAt = try c.decodeIfPresent(Date.self, forKey: .heardAt) ?? updatedAt
        self.rewoundSeconds = try c.decodeIfPresent(Double.self, forKey: .rewoundSeconds)
            ?? (wasPlaying ? Self.playingRewindSeconds : 0)
        self.movedAfterPause = try c.decodeIfPresent(Bool.self, forKey: .movedAfterPause) ?? false
        self.audioTextOffset = try c.decodeIfPresent(Int.self, forKey: .audioTextOffset) ?? 0
        self.estimatedTime = try c.decodeIfPresent(Bool.self, forKey: .estimatedTime) ?? false
    }
}

protocol ResumeStorage: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ value: Data?, forKey key: String)
}

/// Adapter instead of a direct `UserDefaults: ResumeStorage` conformance.
/// Adding `func set(_ value: Data?, forKey key: String)` straight on the
/// `UserDefaults` class pollutes Swift's overload resolution for *every*
/// `UserDefaults.set(_:forKey:)` call in the module whose argument is
/// `Data`/`Data?` — including unrelated call sites like
/// `LibraryStore.persist()`, which got silently rerouted through this
/// witness on a background queue and posted
/// `NSUserDefaultsDidChangeNotification` off the main thread, crashing a
/// MainActor-isolated Combine subscriber in `IOSRootContainerController`.
/// A wrapper type keeps the conformance scoped to `ResumeStore`.
final class UserDefaultsResumeStorage: ResumeStorage {
    fileprivate let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func data(forKey key: String) -> Data? {
        defaults.data(forKey: key)
    }

    func set(_ value: Data?, forKey key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

final class ResumeStore {
    private static let storageKey = "audioPlayer.resumeMarkers.v1"

    var backingDefaults: UserDefaults? { (storage as? UserDefaultsResumeStorage)?.defaults }

    private let storage: ResumeStorage
    private var cache: [String: ResumeMarker]
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(storage: ResumeStorage = UserDefaultsResumeStorage(defaults: .standard)) {
        self.storage = storage
        if let data = storage.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: ResumeMarker].self, from: data) {
            self.cache = decoded
        } else {
            self.cache = [:]
        }
    }

    static func key(jobId: String, chapterIndex: Int) -> String {
        "\(jobId)#\(chapterIndex)"
    }

    /// The job id under which a book keeps where it was last heard, by the book's own chapter number. The job
    /// that played and the queue a relaunch rebuilds differ, and so do the positions of a chapter in them.
    static func bookJobId(_ bookID: String) -> String { "book:\(bookID)" }

    func marker(jobId: String, chapterIndex: Int) -> ResumeMarker? {
        cache[Self.key(jobId: jobId, chapterIndex: chapterIndex)]
    }

    /// Makes `positionSeconds` of `marker`'s chapter the place `jobId` opens `chapterIndex` at, keeping when and
    /// how it was heard. A time other than the marker's own has not stepped back yet.
    func adopt(_ marker: ResumeMarker, jobId: String, chapterIndex: Int, positionSeconds: Double) {
        let sameTime = abs(positionSeconds - marker.positionSeconds) < 0.001
        cache[Self.key(jobId: jobId, chapterIndex: chapterIndex)] = ResumeMarker(
            jobId: jobId, chapterIndex: chapterIndex, positionSeconds: positionSeconds,
            wasPlaying: marker.wasPlaying, updatedAt: marker.updatedAt, heardAt: marker.heardAt,
            rewoundSeconds: sameTime ? marker.rewoundSeconds : 0, movedAfterPause: marker.movedAfterPause,
            audioTextOffset: marker.audioTextOffset, estimatedTime: marker.estimatedTime)
        flush()
    }

    func save(
        jobId: String,
        chapterIndex: Int,
        position: TimeInterval,
        wasPlaying: Bool = false,
        heard: Bool = false,
        rewoundSeconds: Double? = nil,
        audioTextOffset: Int = 0,
        estimatedTime: Bool = false,
        now: Date = Date()
    ) {
        let key = Self.key(jobId: jobId, chapterIndex: chapterIndex)
        let previous = cache[key]
        let stored = max(0, position)
        // A paused save at the same place (backgrounding, closing the reader, a relaunch) keeps what the last
        // heard save stepped back; a paused save elsewhere is the listener moving while paused.
        let samePlace = previous.map { abs($0.positionSeconds - stored) < 0.5 } ?? false
        let rewound: Double
        let moved: Bool
        if wasPlaying || heard {
            rewound = rewoundSeconds ?? (wasPlaying ? ResumeMarker.playingRewindSeconds : 0)
            moved = false
        } else if let previous, samePlace {
            rewound = previous.rewoundSeconds
            moved = previous.movedAfterPause
        } else {
            rewound = rewoundSeconds ?? 0
            moved = previous != nil
        }
        let marker = ResumeMarker(
            jobId: jobId,
            chapterIndex: chapterIndex,
            positionSeconds: stored,
            wasPlaying: wasPlaying,
            updatedAt: now,
            heardAt: wasPlaying || heard ? now : previous?.heardAt ?? now,
            rewoundSeconds: rewound,
            movedAfterPause: moved,
            audioTextOffset: audioTextOffset,
            estimatedTime: estimatedTime
        )
        cache[key] = marker
        flush()
    }

    func clear(jobId: String) {
        let prefix = "\(jobId)#"
        cache = cache.filter { !$0.key.hasPrefix(prefix) }
        flush()
    }

    func clearAll() {
        cache.removeAll()
        flush()
    }

    private func flush() {
        let data = try? encoder.encode(cache)
        storage.set(data, forKey: Self.storageKey)
    }
}
