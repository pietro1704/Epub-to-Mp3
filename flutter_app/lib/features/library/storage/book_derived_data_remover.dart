import '../../../services/conversion/local_conversion_record.dart';
import 'local_conversion_store.dart';

import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../../playback/audio_player_interface.dart';
import 'local_fulltext_cache.dart';

/// Removes everything the app derived from a book once the book leaves the
/// library: the cached fulltext, the generated audiobook folder, saved reading
/// and listening positions and local conversion jobs. The imported book file
/// itself and installed voice models are never touched, and it is a no-op for
/// an identity that is not a plain id so it can never build a path outside the
/// app-owned audiobook root.
class BookDerivedDataRemover {
  BookDerivedDataRemover({
    required this.prefs,
    required this.fulltextCache,
    required this.documents,
  });

  final SharedPreferences prefs;
  final LocalFulltextCache fulltextCache;
  final Future<Directory> Function() documents;

  static final _plainId = RegExp(r'^[A-Za-z0-9_-]+$');

  /// Preference keys that belong to [bookId], by exact key or exact prefix.
  static bool ownsKey(String key, String bookId) =>
      key == 'readPos_ch_$bookId' ||
      key == 'readPos_pg_$bookId' ||
      key == 'readPos_sourceChapter_$bookId' ||
      key == 'readPos_offset_$bookId' ||
      key.startsWith('resume:book:$bookId:') ||
      key.startsWith('chapterLayout:$bookId:') ||
      key.startsWith('resume:local-$bookId:') ||
      key.startsWith('resume:listen-$bookId-') ||
      key.startsWith('local-conversion.v1:$bookId:');

  /// Stops [player] first when it is playing this book, so nothing keeps
  /// reading files that are about to be deleted.
  Future<void> remove(String bookId, {AudioPlayerInterface? player}) async {
    if (!_plainId.hasMatch(bookId)) return;
    if (player != null && player.currentBookId == bookId) {
      try {
        await player.pause();
        await player.setQueue(const []);
      } catch (_) {
        // The files below are removed regardless.
      }
      player.currentBookId = null;
    }
    for (final key
        in prefs.getKeys().where((key) => ownsKey(key, bookId)).toList()) {
      await prefs.remove(key);
    }
    await fulltextCache.evict(bookId);
    await _removeAudiobooks(bookId);
  }

  /// Removes only the generated narration audio and its conversion jobs for
  /// [bookId]; the text, positions and the book itself stay.
  Future<void> removeAudio(
    String bookId, {
    AudioPlayerInterface? player,
  }) async {
    if (!_plainId.hasMatch(bookId)) return;
    if (player != null && player.currentBookId == bookId) {
      try {
        await player.pause();
        await player.setQueue(const []);
      } catch (_) {
        // The files below are removed regardless.
      }
      player.currentBookId = null;
    }
    for (final key
        in prefs
            .getKeys()
            .where((key) => key.startsWith('local-conversion.v1:$bookId:'))
            .toList()) {
      await prefs.remove(key);
    }
    LocalConversionJobStore.notifyChanged(bookId);
    await _removeAudiobooks(bookId);
  }

  /// Removes one chapter's kept audio (the file and its receipt) and records the chapter as
  /// not yet converted, so it offers Download again. Only files under the app's audiobook
  /// folder of [bookId] are deleted; the other chapters and the job stay.
  Future<void> removeChapterAudio(String bookId, int chapterIndex) async {
    if (!_plainId.hasMatch(bookId)) return;
    final store = LocalConversionJobStore(prefs);
    final job = await store.load(bookId, 'local-$bookId');
    if (job == null) return;
    final root = '${(await documents()).path}/audiobooks/$bookId/';
    final target = job.chapters.where(
      (chapter) => chapter.index == chapterIndex,
    );
    if (target.isEmpty) return;
    final path = target.first.outputPath;
    if (path != null && path.startsWith(root) && !path.contains('..')) {
      for (final file in [File(path), File('$path.complete.json')]) {
        try {
          if (await FileSystemEntity.type(file.path, followLinks: false) ==
              FileSystemEntityType.file) {
            await file.delete();
          }
        } catch (_) {
          // Derived data is rebuildable; a locked file must not block removal.
        }
      }
    }
    await store.save(
      job.copyWith(
        chapters: [
          for (final chapter in job.chapters)
            chapter.index == chapterIndex
                ? LocalConversionChapter(
                    index: chapter.index,
                    name: chapter.name,
                    textOffset: chapter.textOffset,
                    updatedAt: DateTime.now().toUtc(),
                  )
                : chapter,
        ],
        completedOutputs: [
          for (final output in job.completedOutputs)
            if (output != path) output,
        ],
      ),
    );
  }

  Future<void> _removeAudiobooks(String bookId) async {
    try {
      final target = Directory(
        '${(await documents()).path}/audiobooks/$bookId',
      );
      // Only a real directory owned by the app; a link is never followed.
      if (await FileSystemEntity.type(target.path, followLinks: false) ==
          FileSystemEntityType.directory) {
        await target.delete(recursive: true);
      }
    } catch (_) {
      // Derived data is rebuildable; a locked file must not block removal.
    }
  }
}
