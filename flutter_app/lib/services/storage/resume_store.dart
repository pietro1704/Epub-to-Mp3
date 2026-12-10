import 'package:shared_preferences/shared_preferences.dart';

/// Per-job per-chapter playback resume position (seconds), persisted via
/// `shared_preferences`. Mirrors iOS `ResumeStore.swift`.
class ResumeStore {
  ResumeStore(this._prefs);
  final SharedPreferences _prefs;

  static String _key(String jobId, int chapterIndex) =>
      'resume:$jobId:$chapterIndex';

  Future<void> save(String jobId, int chapterIndex, double seconds) async {
    await _prefs.setDouble(_key(jobId, chapterIndex), seconds);
  }

  double? load(String jobId, int chapterIndex) =>
      _prefs.getDouble(_key(jobId, chapterIndex));

  Future<void> clear(String jobId, int chapterIndex) async {
    await _prefs.remove(_key(jobId, chapterIndex));
  }

  // Book-level resume (saves last chapter + position within it).

  /// [heardAt] is when the book's audio was last heard (saved while playing, or at
  /// the pause that stopped it): the start of the pause a resume rewinds after.
  /// A save without it at another place records that the listener moved while
  /// the book was paused (RESUME-REWIND-PER-BOOK); a save with it clears that.
  Future<void> saveBookPosition(
    String bookId,
    int chapterIndex,
    double seconds, {
    DateTime? heardAt,
    int textOffset = 0,
  }) async {
    // Decide the move before writing, then write the position first: the
    // flag must not delay the position other readers wait for.
    final movedKey = 'resume:book:$bookId:movedAfterPause';
    final previous = heardAt == null ? loadBookPosition(bookId) : null;
    final moved =
        previous != null &&
        (previous.chapter != chapterIndex ||
            (previous.seconds - seconds).abs() > _sameplaceSeconds);
    await _prefs.setInt('resume:book:$bookId:chapter', chapterIndex);
    await _prefs.setDouble('resume:book:$bookId:position', seconds);
    await _prefs.setInt('resume:book:$bookId:textOffset', textOffset);
    if (heardAt != null) {
      await _prefs.setInt(
        'resume:book:$bookId:heardAt',
        heardAt.millisecondsSinceEpoch,
      );
      await _prefs.remove(movedKey);
    } else if (moved) {
      await _prefs.setBool(movedKey, true);
    }
  }

  /// Saves this close to the previous one are at the same place.
  static const _sameplaceSeconds = 0.5;

  /// Whether the listener moved since the book was last heard.
  bool loadBookMovedAfterPause(String bookId) =>
      _prefs.getBool('resume:book:$bookId:movedAfterPause') ?? false;

  /// When the book was last heard; null before any listening was saved.
  DateTime? loadBookHeardAt(String bookId) {
    final milliseconds = _prefs.getInt('resume:book:$bookId:heardAt');
    return milliseconds == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(milliseconds);
  }

  /// [textOffset] is where the saved chapter's audio starts in its text; null for a save made
  /// before it was recorded.
  ({int chapter, double seconds, int? textOffset})? loadBookPosition(String bookId) {
    final ch = _prefs.getInt('resume:book:$bookId:chapter');
    if (ch == null) return null;
    final pos = _prefs.getDouble('resume:book:$bookId:position') ?? 0.0;
    return (
      chapter: ch,
      seconds: pos,
      textOffset: _prefs.getInt('resume:book:$bookId:textOffset'),
    );
  }
}
