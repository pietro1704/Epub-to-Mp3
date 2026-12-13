import Combine
import Foundation

/// Keeps the playback speed consistent across the app. The general speed (Settings) applies to a book
/// without its own speed; a speed chosen in the player is recorded on the playing book, or becomes the
/// general speed when no book is bound. Which speed wins is converter-core's rule (`PlaybackSpeedPolicy`).
@MainActor
final class PlaybackRateSync {
    private var cancellables: Set<AnyCancellable> = []
    private let settings: AppSettings
    private let player: AudioPlayer
    private let library: LibraryStore?
    private let policy: PlaybackSpeedPolicy

    init(settings: AppSettings, player: AudioPlayer, library: LibraryStore? = nil,
         policy: PlaybackSpeedPolicy = PlaybackSpeedPolicy()) {
        self.settings = settings
        self.player = player
        self.library = library
        self.policy = policy
        applyRate()
        settings.$playbackRate.removeDuplicates()
            // `@Published` announces before the value is stored: apply the announced one.
            .sink { [weak self] general in self?.applyRate(general: general) }
            .store(in: &cancellables)
        player.$rate.dropFirst().removeDuplicates()
            .sink { [weak self] rate in self?.record(rate) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .playingBookDidChange)
            .filter { [weak player] in ($0.object as? UserDefaults) === player?.location.defaults }
            .sink { [weak self] _ in self?.applyRate() }
            .store(in: &cancellables)
    }

    private var playingBookID: String? {
        guard let id = player.location.playingBookID, !id.isEmpty else { return nil }
        return id
    }

    private func applyRate(general: PlaybackRate? = nil) {
        let bookSpeed = playingBookID.flatMap { library?.playbackSpeed(of: $0) }
        let rate = policy.speed(bookSpeed: bookSpeed, general: general ?? settings.playbackRate)
        if player.rate != rate { player.setRate(rate) }
    }

    private func record(_ rate: PlaybackRate) {
        if let id = playingBookID, let library {
            guard rate != policy.speed(bookSpeed: library.playbackSpeed(of: id), general: settings.playbackRate) else { return }
            if let speed = policy.recorded(rate) { library.setPlaybackSpeed(speed, of: id) }
        } else if settings.playbackRate != rate {
            settings.playbackRate = rate
        }
    }
}
