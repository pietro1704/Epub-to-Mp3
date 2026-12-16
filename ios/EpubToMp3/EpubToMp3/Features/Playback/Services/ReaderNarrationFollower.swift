import Combine
import Foundation

/// Whole-book scroll: whether the spoken character of a mounted neighbour chapter (reader position, rendered
/// character offset) is already on screen. nil when the neighbour is not mounted or scroll is per chapter.
typealias NarrationNeighbourVisibility = (_ readerChapter: Int, _ characterOffset: (String) -> Int) -> Bool?

/// Connects the pure `ReaderFollowNarration` rules to a reader: it listens to the player's explicit jumps, is told
/// about manual page turns, and on every pairing refresh asks the reader to move to the spoken passage when it must.
/// Platform-neutral: the reader supplies how to read the narration state and how to move itself.
@MainActor
final class ReaderNarrationFollower {
    private var rules = ReaderFollowNarration() {
        didSet { if oldValue.isSuspended != rules.isSuspended { onSuspensionChange?() } }
    }
    /// Called when following pauses or resumes, so the reader can offer to resume it.
    var onSuspensionChange: (() -> Void)?
    private var subscriptions: Set<AnyCancellable> = []
    private let jumps: AnyPublisher<Void, Never>
    private let isNarrating: () -> Bool
    private let follow: () -> Void
    /// Set while the reader moves itself, so a follow is never mistaken for a manual page turn.
    private(set) var isRevealing = false

    /// - Parameters:
    ///   - jumps: fires when the user moves the narration itself (seek, skip, chapter, play-from-here).
    ///   - isNarrating: true while this reader's book is being narrated (playing).
    ///   - follow: moves the reader to the spoken passage.
    init(jumps: AnyPublisher<Void, Never>, isNarrating: @escaping () -> Bool, follow: @escaping () -> Void) {
        self.jumps = jumps
        self.isNarrating = isNarrating
        self.follow = follow
    }

    var isSuspended: Bool { rules.isSuspended }

    func start(onJump: @escaping () -> Void) {
        jumps.sink { [weak self] in
            self?.rules.apply(.explicitNarrationJump)
            onJump()
        }
        .store(in: &subscriptions)
    }

    /// Everything a reader watches on the player: jumps, the audible position and state changes. It also
    /// registers the reader's page numbers.
    func observe(_ player: AudioPlayer, pages: ReaderPageSource, onJump: @escaping () -> Void,
                 refresh: @escaping () -> Void) {
        player.readerPages = pages
        start(onJump: onJump)
        player.playbackClock.audioOutput.$position
            .throttle(for: .milliseconds(400), scheduler: DispatchQueue.main, latest: true)
            .sink { _ in refresh() }
            .store(in: &subscriptions)
        // Paused, nothing else ticks when the map of a converter-numbered job arrives.
        player.playbackClock.audioOutput.$chapterMapRevision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { _ in refresh() }
            .store(in: &subscriptions)
        player.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { refresh() }
            .store(in: &subscriptions)
    }

    func stop() { subscriptions.removeAll() }

    func userTurnedThePage() {
        guard !isRevealing else { return }
        rules.apply(.manualPageTurn)
    }

    /// The user asked to go to the narrated passage ("Go to reading").
    func userAskedToGoToReading() { rules.apply(.goToReading) }

    /// Call with the freshly computed pairing; moves the reader when the narration left the visible page.
    /// A reader that knows the narrated page passes it, so its own movement is told apart from the narration's.
    func evaluate(paired: Bool, spokenPage: Int? = nil, pages: (shown: Int, narrated: Int)? = nil) {
        guard rules.shouldFollow(paired: paired, isNarrating: isNarrating(), spokenPage: spokenPage, pages: pages) else { return }
        isRevealing = true
        defer { isRevealing = false }
        follow()
    }
}

#if os(iOS)
extension ReaderNarrationFollower {
    /// The follower of an iOS reader: it follows `player` while it narrates `bookID`.
    convenience init(player: AudioPlayer, bookID: String, reveal: @escaping (ReaderPlaybackLocation) -> Void) {
        self.init(
            jumps: player.narrationJumps.eraseToAnyPublisher(),
            isNarrating: { player.isPlaying && player.isPlaybackForReaderBook(bookID) },
            follow: {
                guard let location = ReaderPlaybackLocation(player: player) else { return }
                reveal(location)
            })
    }
}
#endif
