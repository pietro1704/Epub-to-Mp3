import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../services/conversion/converter_core_json.dart';
import '../../services/conversion/local_conversion_record.dart';
import '../../services/storage/local_conversion_store.dart';
import '../../state/providers.dart';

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

/// What a contents row offers for a chapter's audio (decided by converter-core).
enum ChapterRowAction { download, working, retry, remove }

/// How a contents row describes a chapter's audio, when it does.
enum ChapterRowSubtitle { downloaded, preparing, failed }

class ChapterRow {
  const ChapterRow(this.action, this.subtitle);
  final ChapterRowAction action;
  final ChapterRowSubtitle? subtitle;

  factory ChapterRow.fromJson(Map<dynamic, dynamic> json) => ChapterRow(
    ChapterRowAction.values.byName(json['action'] as String),
    switch (json['subtitle']) {
      final String name => ChapterRowSubtitle.values.byName(name),
      _ => null,
    },
  );
}

/// The row of every chapter that has audio or work in progress; the others show [idle].
class ChapterRows {
  const ChapterRows(this.rows, this.idle);
  const ChapterRows.empty()
    : rows = const {},
      idle = const ChapterRow(ChapterRowAction.download, null);

  final Map<int, ChapterRow> rows;
  final ChapterRow idle;

  ChapterRow of(int chapter) => rows[chapter] ?? idle;
}

/// The rows of the book's local conversion [job], as converter-core reads it.
ChapterRows chapterAudioRows(LocalConversionJob? job) {
  if (job == null) return const ChapterRows.empty();
  final answer = ConverterCoreJson.shared.chapterAudioState(job.toJson());
  return ChapterRows({
    for (final entry in (answer['rows'] as Map).entries)
      int.parse(entry.key as String): ChapterRow.fromJson(entry.value as Map),
  }, ChapterRow.fromJson(answer['idleRow'] as Map));
}

Stream<T> _bookJobValues<T>(
  Ref ref,
  String bookId,
  T Function(LocalConversionJob?) read,
) {
  final store = ref.watch(localConversionJobStoreProvider);
  final values = StreamController<T>();
  var latest = 0;
  Future<void> load() async {
    final turn = ++latest;
    try {
      final job = await store.load(bookId, 'local-$bookId');
      if (turn == latest && !values.isClosed) values.add(read(job));
    } catch (error, stack) {
      if (!values.isClosed) values.addError(error, stack);
    }
  }

  final changes = LocalConversionJobStore.changes
      .where((changed) => changed == bookId)
      .listen((_) => load());
  ref.onDispose(() {
    changes.cancel();
    values.close();
  });
  load();
  return values.stream;
}

/// The one live source of a book's chapter audio states, for every view.
final bookChapterAudioProvider = StreamProvider.autoDispose
    .family<Map<int, ChapterAudioState>, String>(
      (ref, bookId) => _bookJobValues(ref, bookId, chapterAudioStates),
    );

/// The live row (control and subtitle) of each chapter of a book's contents.
final bookChapterRowsProvider = StreamProvider.autoDispose
    .family<ChapterRows, String>(
      (ref, bookId) => _bookJobValues(ref, bookId, chapterAudioRows),
    );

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
    required this.downloadChapter,
    required this.removeChapter,
  });
  final Future<void> Function() downloadAll;
  final Future<void> Function() cancel;
  final Future<void> Function(int chapterIndex) retryFrom;

  /// Prepares one chapter's audio first (the rest of the book follows).
  final Future<void> Function(int chapterIndex) downloadChapter;

  /// Deletes the kept audio of one chapter.
  final Future<void> Function(int chapterIndex) removeChapter;
}

/// Bulk audio actions of the contents menu (mirrors the 16e contents "more" menu).
enum ContentsDownloadAction { downloadAll, cancel, retryFailed }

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
    if (states.containsValue(ChapterAudioState.failed))
      ContentsDownloadAction.retryFailed,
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

/// The trailing control of a contents row: download, working, retry or remove.
class ChapterRowControl extends StatelessWidget {
  const ChapterRowControl({
    required this.row,
    required this.onDownload,
    required this.onRemove,
    super.key,
  });

  final ChapterRow row;
  final VoidCallback onDownload;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return switch (row.action) {
      ChapterRowAction.working => SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          semanticsLabel: t.tocAudioConverting,
        ),
      ),
      ChapterRowAction.download => IconButton(
        key: const ValueKey('chapter-row-download'),
        tooltip: t.tocDownloadChapter,
        icon: const Icon(Icons.download_outlined),
        onPressed: onDownload,
      ),
      ChapterRowAction.retry => IconButton(
        key: const ValueKey('chapter-row-retry'),
        tooltip: t.tocRetryFailed,
        icon: const Icon(Icons.refresh),
        onPressed: onDownload,
      ),
      ChapterRowAction.remove => IconButton(
        key: const ValueKey('chapter-row-remove'),
        tooltip: t.tocRemoveDownload,
        icon: const Icon(Icons.delete_outline),
        onPressed: onRemove,
      ),
    };
  }
}

/// The line under a contents row title that says what the chapter's audio is doing.
String? chapterRowSubtitle(AppLocalizations t, ChapterRowSubtitle? subtitle) =>
    switch (subtitle) {
      ChapterRowSubtitle.downloaded => t.tocDownloaded,
      ChapterRowSubtitle.preparing => t.tocAudioPreparing,
      ChapterRowSubtitle.failed => t.tocDownloadFailed,
      null => null,
    };
