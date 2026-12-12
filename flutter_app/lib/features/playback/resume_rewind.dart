import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/conversion/converter_core_json.dart';
import '../../services/storage/resume_store.dart';

ConverterCoreJson? _platformCore() =>
    ConverterCoreJson.available ? ConverterCoreJson.shared : null;

/// The pause lengths that have their own rewind: brief (under 5 minutes),
/// short (5 minutes or more) and long (1 day or more). converter-core owns the
/// thresholds.
enum RewindLength { micro, short, long }

/// How far a book steps back when it resumes after a pause
/// (RESUME-REWIND-AFTER-PAUSE, RESUME-REWIND-PER-BOOK). converter-core owns the
/// rule (pause lengths, defaults, book over app-wide values, clamping to the
/// chapter start); this supplies the book's last listening time, whether the
/// listener moved while it was paused, and the app-wide and book choices.
/// Without converter-core nothing rewinds.
class ResumeRewind {
  ResumeRewind({
    required SharedPreferences preferences,
    this._core,
    DateTime Function()? now,
  }) : _store = ResumeStore(preferences),
       _books = BookResumeRewinds(preferences),
       _now = now ?? DateTime.now;

  final ResumeStore _store;
  final BookResumeRewinds _books;
  final ConverterCoreJson? _core;
  final DateTime Function() _now;

  /// A player more than this far from the saved place was moved while paused.
  static const _moveToleranceSeconds = 1.0;

  /// Seconds to step back from [positionSeconds] (in the current chapter) of
  /// [bookId]; null app-wide settings use converter-core's defaults.
  double seconds(
    String bookId,
    double positionSeconds, {
    int? microSeconds,
    int? shortSeconds,
    int? longSeconds,
  }) {
    final heardAt = _store.loadBookHeardAt(bookId);
    final saved = _store.loadBookPosition(bookId);
    final moved =
        _store.loadBookMovedAfterPause(bookId) ||
        (saved != null &&
            (saved.seconds - positionSeconds).abs() > _moveToleranceSeconds);
    try {
      final result = (_core ?? _platformCore())?.playbackResumeRewind({
        'pausedAtMs': ?heardAt?.millisecondsSinceEpoch,
        'nowMs': _now().millisecondsSinceEpoch,
        'positionSeconds': positionSeconds,
        'microRewindSeconds': ?microSeconds,
        'shortRewindSeconds': ?shortSeconds,
        'longRewindSeconds': ?longSeconds,
        'bookMicroRewindSeconds': ?_books.seconds(bookId, RewindLength.micro),
        'bookShortRewindSeconds': ?_books.seconds(bookId, RewindLength.short),
        'bookLongRewindSeconds': ?_books.seconds(bookId, RewindLength.long),
        if (moved) 'movedAfterPause': true,
      });
      final seconds = result?['rewindSeconds'];
      return seconds is num ? seconds.toDouble() : 0;
    } on Object catch (error) {
      debugPrint('Resume rewind unavailable: $error');
      return 0;
    }
  }
}

/// Each book's own rewinds, chosen in its reader settings; a missing value
/// ("Use default") follows the app-wide setting. Same `resume:book:` prefix as
/// the rest of the book's resume state, so removing the book clears them.
class BookResumeRewinds {
  BookResumeRewinds(this._prefs);
  final SharedPreferences _prefs;

  static String _key(String bookId, RewindLength length) =>
      'resume:book:$bookId:rewind${switch (length) {
        RewindLength.micro => 'Micro',
        RewindLength.short => 'Short',
        RewindLength.long => 'Long',
      }}';

  int? seconds(String bookId, RewindLength length) =>
      _prefs.getInt(_key(bookId, length));

  /// Null removes the book's value.
  Future<void> set(String bookId, RewindLength length, int? seconds) =>
      seconds == null
      ? _prefs.remove(_key(bookId, length))
      : _prefs.setInt(_key(bookId, length), seconds);
}

/// The rewind choices the settings show, as converter-core defines them.
class ResumeRewindOptions {
  const ResumeRewindOptions({
    required this.options,
    required this.shortDefault,
    required this.longDefault,
    required this.microOptions,
    required this.microDefault,
  });

  final List<int> options;
  final int shortDefault;
  final int longDefault;
  final List<int> microOptions;
  final int microDefault;

  /// Null when converter-core (or this rule in it) is unavailable.
  static ResumeRewindOptions? fromCore([ConverterCoreJson? core]) {
    try {
      final json = (core ?? _platformCore())?.playbackResumeRewindOptions();
      if (json == null) return null;
      return ResumeRewindOptions(
        options: [for (final value in json['options'] as List) value as int],
        shortDefault: json['shortRewindSeconds'] as int,
        longDefault: json['longRewindSeconds'] as int,
        microOptions: [
          for (final value in json['microOptions'] as List) value as int,
        ],
        microDefault: json['microRewindSeconds'] as int,
      );
    } on Object catch (error) {
      debugPrint('Resume rewind options unavailable: $error');
      return null;
    }
  }

  /// The choices for [length].
  List<int> choices(RewindLength length) =>
      length == RewindLength.micro ? microOptions : options;

  /// converter-core's default for [length].
  int defaultSeconds(RewindLength length) => switch (length) {
    RewindLength.micro => microDefault,
    RewindLength.short => shortDefault,
    RewindLength.long => longDefault,
  };

  /// [saved] when it is one of [length]'s choices, otherwise null.
  int? valid(int? saved, RewindLength length) =>
      saved != null && choices(length).contains(saved) ? saved : null;

  /// The saved choice when it is one of [length]'s choices, otherwise the default.
  int selected(int? saved, RewindLength length) =>
      valid(saved, length) ?? defaultSeconds(length);
}
