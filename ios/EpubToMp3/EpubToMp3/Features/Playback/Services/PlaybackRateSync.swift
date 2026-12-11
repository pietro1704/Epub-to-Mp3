import Combine

/// Keeps the Settings speed and the player's speed as one preference:
/// the saved speed is applied to the player on creation, and a speed
/// chosen in the player is saved back.
@MainActor
final class PlaybackRateSync {
    private var cancellables: Set<AnyCancellable> = []

    init(settings: AppSettings, player: AudioPlayer) {
        settings.$playbackRate.removeDuplicates()
            .sink { [weak player] rate in
                if player?.rate != rate { player?.setRate(rate) }
            }
            .store(in: &cancellables)
        player.$rate.dropFirst().removeDuplicates()
            .sink { [weak settings] rate in
                if settings?.playbackRate != rate { settings?.playbackRate = rate }
            }
            .store(in: &cancellables)
    }
}
