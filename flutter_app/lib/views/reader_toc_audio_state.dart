import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../services/conversion/converter_core_json.dart';
import '../services/conversion/local_conversion_record.dart';
import '../services/storage/local_conversion_store.dart';
import '../state/providers.dart';

/// What the contents lists show next to a chapter about its narration audio
/// (mirrors the 16e per-chapter audio state in the contents screen).
enum ChapterAudioState { ready, converting, failed }

/// The audio state per 0-based chapter index from the book's local
/// conversion [job], as converter-core reads it. Chapters without audio and
/// with nothing in progress have no entry.
Map<int, ChapterAudioState> chapterAudioStates(LocalConversionJob? job) {
  if (job == null) return const {};
  final chapters =
      ConverterCoreJson.shared.chapterAudioState(job.toJson())['chapters']
          as Map;
  return {
    for (final entry in chapters.entries)
      int.parse(entry.key as String): ChapterAudioState.values.byName(
        entry.value as String,
      ),
  };
}

/// The one live source of a book's chapter audio states, for every view.
final bookChapterAudioProvider = StreamProvider.autoDispose
    .family<Map<int, ChapterAudioState>, String>((ref, bookId) {
      final store = ref.watch(localConversionJobStoreProvider);
      final states = StreamController<Map<int, ChapterAudioState>>();
      var latest = 0;
      Future<void> read() async {
        final turn = ++latest;
        try {
          final job = await store.load(bookId, 'local-$bookId');
          if (turn == latest && !states.isClosed) {
            states.add(chapterAudioStates(job));
          }
        } catch (error, stack) {
          if (!states.isClosed) states.addError(error, stack);
        }
      }

      final changes = LocalConversionJobStore.changes
          .where((changed) => changed == bookId)
          .listen((_) => read());
      ref.onDispose(() {
        changes.cancel();
        states.close();
      });
      read();
      return states.stream;
    });

/// The mark of one chapter's audio state.
class ChapterAudioIndicator extends StatelessWidget {
  const ChapterAudioIndicator(this.state, {super.key});

  final ChapterAudioState state;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return switch (state) {
      ChapterAudioState.ready => Icon(
        Icons.check_circle,
        semanticLabel: t.tocAudioReady,
      ),
      ChapterAudioState.converting => SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          semanticsLabel: t.tocAudioConverting,
        ),
      ),
      ChapterAudioState.failed => Icon(
        Icons.error_outline,
        semanticLabel: t.tocAudioFailed,
      ),
    };
  }
}

/// What the reader needs from the playback session for the contents menu.
class ReaderDownloadActions {
  const ReaderDownloadActions({
    required this.downloadAll,
    required this.cancel,
    required this.retryFrom,
    required this.shareAudio,
  });
  final Future<void> Function() downloadAll;
  final Future<void> Function() cancel;
  final Future<void> Function(int chapterIndex) retryFrom;
  final Future<void> Function() shareAudio;
}

/// Bulk audio actions of the contents menu (mirrors the 16e contents "more" menu).
enum ContentsDownloadAction { downloadAll, cancel, retryFailed, shareAudio }

/// The actions that apply to [states] for a book of [chapterCount] chapters:
/// Cancel while a chapter converts (Download waits for it to end), Download
/// while some chapter has no audio, Retry when a chapter failed.
List<ContentsDownloadAction> contentsDownloadActions(
  Map<int, ChapterAudioState> states,
  int chapterCount,
) {
  final converting = states.containsValue(ChapterAudioState.converting);
  final ready = states.values.where((s) => s == ChapterAudioState.ready).length;
  return [
    if (converting) ContentsDownloadAction.cancel,
    if (!converting && ready < chapterCount) ContentsDownloadAction.downloadAll,
    if (states.containsValue(ChapterAudioState.failed)) ContentsDownloadAction.retryFailed,
    if (ready > 0) ContentsDownloadAction.shareAudio,
  ];
}

/// The lowest 0-based chapter index whose conversion failed, if any.
int? firstFailedChapter(Map<int, ChapterAudioState> states) {
  final failed = [
    for (final e in states.entries)
      if (e.value == ChapterAudioState.failed) e.key,
  ]..sort();
  return failed.isEmpty ? null : failed.first;
}
