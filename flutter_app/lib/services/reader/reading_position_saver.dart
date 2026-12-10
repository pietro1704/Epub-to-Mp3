import 'dart:async';

import '../../models/app_settings.dart';
import '../conversion/converter_core_json.dart';

/// Writes the reading position of one book (card PERF-FLUTTER-POSITION-RESUME-IN-RUST).
class ReadingPositionSaver {
  ReadingPositionSaver({
    required MirrorAppSettings settings,
    required String bookId,
    required int chapterCount,
    ConverterCoreJson? core,
    Duration debounce = const Duration(seconds: 1),
  }) : _settings = settings,
       _bookId = bookId;

  final MirrorAppSettings _settings;
  final String _bookId;

  void chapterChanged(int chapter) =>
      unawaited(_settings.saveChapterIndex(chapter, _bookId));

  void offsetChanged(int chapter, int offset) =>
      unawaited(_settings.saveSourceOffset(_bookId, chapter, offset));

  Future<void> flush() async {}

  Future<void> dispose() async {}
}
