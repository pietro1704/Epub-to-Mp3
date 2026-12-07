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
  Future<void> saveBookPosition(
      String bookId, int chapterIndex, double seconds,
      {DateTime? heardAt}) async {
    await _prefs.setInt('resume:book:$bookId:chapter', chapterIndex);
    await _prefs.setDouble('resume:book:$bookId:position', seconds);
    if (heardAt != null) {
      await _prefs.setInt(
          'resume:book:$bookId:heardAt', heardAt.millisecondsSinceEpoch);
    }
  }

  /// When the book was last heard; null before any listening was saved.
  DateTime? loadBookHeardAt(String bookId) {
    final milliseconds = _prefs.getInt('resume:book:$bookId:heardAt');
    return milliseconds == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(milliseconds);
  }

  ({int chapter, double seconds})? loadBookPosition(String bookId) {
    final ch = _prefs.getInt('resume:book:$bookId:chapter');
    if (ch == null) return null;
    final pos = _prefs.getDouble('resume:book:$bookId:position') ?? 0.0;
    return (chapter: ch, seconds: pos);
  }
}
