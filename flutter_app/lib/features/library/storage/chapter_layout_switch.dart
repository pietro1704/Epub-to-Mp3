import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/ebook_fulltext.dart';
import '../../../services/conversion/embedded_converter.dart';
import 'bookmark_store.dart';
import 'chapter_layout_migration.dart';

/// Must finish before the reader, playback or a conversion uses a book with one
/// chapter per EPUB file. Runs once per book; nothing saved is deleted.
Future<void> switchChapterLayout({
  required String bookId,
  required String inputPath,
  required EmbeddedConverter converter,
  required SharedPreferences prefs,
  required BookmarkStore bookmarks,
  EbookFulltext? perFile,
  Future<Directory> Function() documents = getApplicationDocumentsDirectory,
}) async {
  if (converter is! FoldedLayoutParser ||
      !inputPath.toLowerCase().endsWith('.epub') ||
      (prefs.getBool(ChapterLayoutMigration.doneKey(bookId)) ?? false)) {
    return;
  }
  final split =
      perFile ?? await converter.parse(inputPath: inputPath, jobId: bookId);
  final folded = await (converter as FoldedLayoutParser).parseFolded(
    inputPath: inputPath,
  );
  if (folded.chapters.length != split.chapters.length) {
    await _setAsideOfflineCopies(bookId, await documents());
  }
  final moved = await ChapterLayoutMigration(prefs)
      .run(bookId, folded: folded.chapters, perFile: split.chapters);
  bookmarks.reload();
  if (!moved) {
    debugPrint('switchChapterLayout: saved positions of $bookId not moved');
  }
}

/// Offline copies are named by chapter number, so a new download would
/// overwrite another chapter's audio. They leave `downloads/`, which the cache
/// eviction also cleans.
Future<void> _setAsideOfflineCopies(String bookId, Directory documents) async {
  final copies = Directory('${documents.path}/downloads/$bookId');
  if (!await copies.exists()) return;
  final kept = Directory('${documents.path}/downloads-folded-layout/$bookId');
  if (await kept.exists()) return;
  await kept.parent.create(recursive: true);
  await copies.rename(kept.path);
}
