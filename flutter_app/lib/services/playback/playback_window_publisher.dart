import 'dart:async';

/// Publishes the chapter listening is in so the running conversion keeps its playback window
/// around it.
final class PlaybackWindowPublisher {
  /// The chapter last published; null until one is, or after a job is replaced.
  int? requestedChapterIndex;
  StreamController<int> _changes = StreamController<int>.broadcast();

  void publish(int chapterIndex) {
    if (chapterIndex < 0 || requestedChapterIndex == chapterIndex) {
      return;
    }
    requestedChapterIndex = chapterIndex;
    if (!_changes.isClosed) {
      _changes.add(chapterIndex);
    }
  }

  /// Chapter changes from now on, preceded by one chosen while the job for
  /// [initial] was still starting: nobody was listening when it was published.
  Stream<int> changesSince(int initial) {
    final changes = _changes.stream;
    return Stream<int>.multi((controller) {
      final subscription = changes.listen(
        controller.add,
        onDone: controller.close,
      );
      final latest = requestedChapterIndex;
      if (latest != null && latest != initial) controller.add(latest);
      controller.onCancel = subscription.cancel;
    });
  }

  void close({bool recreate = false}) {
    final stream = _changes;
    _changes = StreamController<int>.broadcast();
    unawaited(stream.close());
    if (!recreate) _changes.close();
  }
}
