extension ManualConversionSession {
    /// A player already on this run adopts chapters that finish while it plays.
    func offerReadyChapters(to player: AudioPlayer) {
        guard isRunning, let snapshot = readySnapshot(), let current = player.snapshot,
              current.jobId == snapshot.jobId,
              current.playableChapters.count < snapshot.playableChapters.count else { return }
        player.updateSnapshot(snapshot)
    }
}
