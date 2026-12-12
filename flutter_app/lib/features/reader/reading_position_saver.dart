import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../models/app_settings.dart';
import '../../services/conversion/converter_core_json.dart';

/// Writes the reading position of one book (card PERF-FLUTTER-POSITION-RESUME-IN-RUST).
///
/// The only writer of the `readPos_*` keys of the open reader. A scroll reports its offset many
/// times a second and Android rewrites the whole preferences file per write, so offsets are
/// coalesced: the latest one is written once the user pauses for [debounce], when the app leaves
/// the foreground and when the reader closes. A chapter change is a meaningful change and writes
/// at once. Whether a position may replace the saved one is converter-core's
/// `reading_position::decide_save`, the rule the iPhone uses.
class ReadingPositionSaver with WidgetsBindingObserver {
  ReadingPositionSaver({
    required this._settings,
    required this._bookId,
    required this._chapterCount,
    this._core,
    this.debounce = const Duration(seconds: 1),
  }) {
    WidgetsBinding.instance.addObserver(this);
  }

  final MirrorAppSettings _settings;
  final String _bookId;
  final int _chapterCount;
  final ConverterCoreJson? _core;
  final Duration debounce;

  Timer? _timer;
  bool _disposed = false;
  ({int chapter, int offset})? _pending;

  /// The reader moved to [chapter]: writes it now, after the offset still pending in the
  /// chapter the user leaves.
  void chapterChanged(int chapter) {
    _flushPending();
    if (!_allowed(chapter)) return;
    if (_settings.savedReadingPosition(_bookId)?.chapter == chapter) return;
    unawaited(_settings.saveChapterIndex(chapter, _bookId));
  }

  /// The visible text offset (Unicode scalars) of [chapter] changed.
  void offsetChanged(int chapter, int offset) {
    _pending = (chapter: chapter, offset: offset);
    if (_disposed) return _flushPending();
    _timer?.cancel();
    _timer = Timer(debounce, _flushPending);
  }

  /// Writes the pending offset now.
  Future<void> flush() async => _flushPending();

  void _flushPending() {
    _timer?.cancel();
    _timer = null;
    final pending = _pending;
    _pending = null;
    if (pending == null || !_allowed(pending.chapter)) return;
    if (_settings.recordedSourcePosition(_bookId) == pending) return;
    unawaited(
      _settings.saveSourceOffset(_bookId, pending.chapter, pending.offset),
    );
  }

  /// converter-core decides; an older library without the rule keeps any in-range chapter.
  bool _allowed(int chapter) {
    final request = {
      // The saved place is read synchronously when the reader opens: nothing is left to resolve.
      'restoreResolved': true,
      'candidate': {'chapterIndex': chapter},
      'chapterCount': _chapterCount,
    };
    try {
      final decision = (_core ?? ConverterCoreJson.shared)
          .readingPositionDecideSave(request);
      if (decision != null) return decision['write'] == true;
    } on Object catch (error) {
      debugPrint('Reading position decision unavailable: $error');
    }
    return chapter >= 0 && chapter < _chapterCount;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _flushPending();
  }

  Future<void> dispose() async {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _flushPending();
  }
}
