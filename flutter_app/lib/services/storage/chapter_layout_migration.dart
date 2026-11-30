import 'package:shared_preferences/shared_preferences.dart';

import '../../models/ebook_fulltext.dart';

/// Moves what a reader saved for one book to the one-chapter-per-file layout.
/// Audio positions and conversions are not handled here: they depend on files.
class ChapterLayoutMigration {
  ChapterLayoutMigration(this._prefs);

  final SharedPreferences _prefs;

  static String backupKey(String bookId) => 'chapterLayout:$bookId:backup';
  static String doneKey(String bookId) => 'chapterLayout:$bookId:done';

  /// False when [perFile] is not an exact split of [folded]; nothing changes.
  Future<bool> run(
    String bookId, {
    required List<FulltextChapter> folded,
    required List<FulltextChapter> perFile,
  }) async => false;
}
