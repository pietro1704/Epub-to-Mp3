import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../conversion/converter_core_json.dart';
import '../storage/resume_store.dart';

ConverterCoreJson? _platformCore() =>
    ConverterCoreJson.available ? ConverterCoreJson.shared : null;

/// How far a book steps back when it resumes after a pause
/// (RESUME-REWIND-AFTER-PAUSE). converter-core owns the rule (pause lengths,
/// defaults, clamping to the chapter start); this supplies the book's last
/// listening time and the user's choices. Without converter-core nothing rewinds.
class ResumeRewind {
  ResumeRewind({
    required SharedPreferences preferences,
    this._core,
    DateTime Function()? now,
  }) : _store = ResumeStore(preferences),
       _now = now ?? DateTime.now;

  final ResumeStore _store;
  final ConverterCoreJson? _core;
  final DateTime Function() _now;

  /// Seconds to step back from [positionSeconds] (in the current chapter) of
  /// [bookId]; null settings use converter-core's defaults.
  double seconds(
    String bookId,
    double positionSeconds, {
    int? shortSeconds,
    int? longSeconds,
  }) {
    final heardAt = _store.loadBookHeardAt(bookId);
    try {
      final result = (_core ?? _platformCore())?.playbackResumeRewind({
        'pausedAtMs': ?heardAt?.millisecondsSinceEpoch,
        'nowMs': _now().millisecondsSinceEpoch,
        'positionSeconds': positionSeconds,
        'shortRewindSeconds': ?shortSeconds,
        'longRewindSeconds': ?longSeconds,
      });
      final seconds = result?['rewindSeconds'];
      return seconds is num ? seconds.toDouble() : 0;
    } on Object catch (error) {
      debugPrint('Resume rewind unavailable: $error');
      return 0;
    }
  }
}

/// The rewind choices the settings show, as converter-core defines them.
class ResumeRewindOptions {
  const ResumeRewindOptions({
    required this.options,
    required this.shortDefault,
    required this.longDefault,
  });

  final List<int> options;
  final int shortDefault;
  final int longDefault;

  /// Null when converter-core (or this rule in it) is unavailable.
  static ResumeRewindOptions? fromCore([ConverterCoreJson? core]) {
    try {
      final json = (core ?? _platformCore())?.playbackResumeRewindOptions();
      if (json == null) return null;
      return ResumeRewindOptions(
        options: [for (final value in json['options'] as List) value as int],
        shortDefault: json['shortRewindSeconds'] as int,
        longDefault: json['longRewindSeconds'] as int,
      );
    } on Object catch (error) {
      debugPrint('Resume rewind options unavailable: $error');
      return null;
    }
  }

  /// The saved choice when it is one of [options], otherwise the default.
  int selected(int? saved, {required bool long}) =>
      saved != null && options.contains(saved)
      ? saved
      : (long ? longDefault : shortDefault);
}
