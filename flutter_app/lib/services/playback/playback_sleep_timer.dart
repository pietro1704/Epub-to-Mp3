import 'dart:async';

/// Counts the sleep timer down once a second and pauses playback when it runs out.
final class PlaybackSleepTimer {
  PlaybackSleepTimer(this._onExpired);

  final void Function() _onExpired;
  Timer? _timer;
  double _remaining = 0;
  final _controller = StreamController<double>.broadcast();

  double get remaining => _remaining;

  Stream<double> get stream => _controller.stream;

  void set(double seconds) {
    _timer?.cancel();
    _remaining = seconds;
    _controller.add(_remaining);
    if (seconds <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _remaining -= 1;
      _controller.add(_remaining);
      if (_remaining <= 0) {
        _timer?.cancel();
        _remaining = 0;
        _controller.add(0);
        _onExpired();
      }
    });
  }

  void cancel() => _timer?.cancel();

  Future<void> close() => _controller.close();
}
