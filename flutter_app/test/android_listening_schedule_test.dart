import 'package:flutter_app/features/conversion/android_converter_channel.dart';
import 'package:flutter_app/features/playback/listening_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

class _Schedule implements ListeningSchedule {
  _Schedule(this.start);
  final int start;
  @override
  void moveTo(int chapterIndex) {}
  @override
  bool permits(int chapterIndex) => chapterIndex == start;
  @override
  void feedback({
    required int chapterIndex,
    required double remainingSeconds,
    required double playbackRate,
  }) {}
  @override
  void observeGeneration(double seconds, int textCharacters) {}
  @override
  void close() {}
}

void main() {
  test(
    'Android plans playback conversion with the converter-core scheduler',
    () {
      final converter = AndroidEmbeddedConverter(scheduleOpener: _Schedule.new);
      expect(converter, isA<ListeningScheduleFactory>());
      final schedule = converter.createListeningSchedule(4);
      expect(schedule.permits(4), isTrue);
      expect(schedule.permits(5), isFalse);
    },
  );
}
