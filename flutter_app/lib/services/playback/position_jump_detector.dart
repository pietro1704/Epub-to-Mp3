/// Tells a seek from natural playback in a stream of position ticks.
///
/// A tick that moves backward or jumps further than [maxStep] is a seek; so is
/// a position that drifted [maxDrift] from the last published one, which keeps
/// a system clock that extrapolates the position (MediaSession) honest. Used by
/// every consumer that must publish on a seek but not on each tick.
class PositionJumpDetector {
  PositionJumpDetector({
    this.maxStep = const Duration(seconds: 2),
    this.maxDrift = const Duration(seconds: 30),
  });

  final Duration maxStep;
  final Duration maxDrift;
  Duration? _last;
  Duration? _published;

  /// Whether [position] needs publishing now. Call once per observed tick.
  bool observe(Duration position) {
    final last = _last;
    final published = _published;
    _last = position;
    final jumped =
        last == null ||
        position < last ||
        position - last > maxStep ||
        published == null ||
        (position - published).abs() >= maxDrift;
    return jumped;
  }

  /// Records that [position] went out, after any publish.
  void markPublished(Duration position) {
    _published = position;
    _last = position;
  }
}
