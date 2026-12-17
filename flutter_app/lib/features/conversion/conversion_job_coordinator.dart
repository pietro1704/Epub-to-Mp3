import 'dart:convert';
import 'dart:io';

import '../../models/tts_preferences.dart';
import 'converter_core_json.dart';
import 'local_conversion_record.dart';
import '../library/storage/local_conversion_store.dart';

class ConversionJobCoordinator {
  ConversionJobCoordinator(
    this.store, {
    DateTime Function()? now,
    this.watchdogTimeout = const Duration(minutes: 30),
  }) : _now = now ?? (() => DateTime.now().toUtc());

  final LocalConversionJobStore store;
  final DateTime Function() _now;
  final Duration watchdogTimeout;

  Future<LocalConversionJob> createJob({
    required String bookId,
    required String jobId,
    required List<LocalConversionChapterSpec> chapters,
    String? conversionOptionsJson,
  }) async {
    final now = _now();
    final job = LocalConversionJob(
      bookId: bookId,
      jobId: jobId,
      conversionOptionsJson:
          conversionOptionsJson ?? const TtsPreferences.appDefaults().optionsJson(),
      chapters: chapters
          .map((c) => LocalConversionChapter(index: c.index, name: c.name))
          .toList(),
      status: LocalConversionJobStatus.pending,
      createdAt: now,
      updatedAt: now,
    );
    await store.save(job);
    return job;
  }

  /// A new listening job starts from the audio the book already has: a chapter that an earlier
  /// job of the same book finished with the same voice options, and whose file still exists, is
  /// marked completed instead of being synthesized again. Only a file that starts at
  /// [expectedTextOffset] is adopted (0: a whole chapter, as a download needs; a chapter made
  /// from the middle by "Play from here" is not), so a newer partial file never hides an older
  /// complete one.
  ///
  /// Whether two option sets make the same audio is converter-core's answer (`sameAudio`), so a
  /// manual conversion, which differs from a listening job in run-only settings, is reused too.
  Future<LocalConversionJob> adoptConverted(
    LocalConversionJob job,
    Iterable<LocalConversionJob> earlier, {
    int expectedTextOffset = 0,
    Map<String, dynamic> Function(Map<String, dynamic> request)? core,
  }) async {
    bool sameAudio(String? a, String? b) {
      if (a == b) return true;
      if (a == null || b == null) return false;
      try {
        final call = core ?? ConverterCoreJson.shared.chapterDownloads;
        return call({
              'events': const <Object>[],
              'sameAudio': {'a': a, 'b': b},
            })['sameAudio'] ==
            true;
      } catch (_) {
        return false;
      }
    }

    final reusable = <int, LocalConversionChapter>{};
    for (final previous in earlier) {
      if (previous.jobId == job.jobId ||
          !sameAudio(previous.conversionOptionsJson, job.conversionOptionsJson)) {
        continue;
      }
      for (final chapter in previous.chapters) {
        final path = chapter.outputPath;
        if (chapter.status == 'completed' &&
            chapter.textOffset == expectedTextOffset &&
            path != null &&
            path.isNotEmpty &&
            File(path).existsSync()) {
          reusable.putIfAbsent(chapter.index, () => chapter);
        }
      }
    }
    var changed = false;
    final chapters = [
      for (final chapter in job.chapters)
        if (chapter.status == 'pending' &&
            reusable[chapter.index] != null &&
            reusable[chapter.index]!.name == chapter.name)
          () {
            changed = true;
            return chapter.copyWith(
              status: 'completed',
              outputPath: reusable[chapter.index]!.outputPath,
              textOffset: reusable[chapter.index]!.textOffset,
              updatedAt: _now(),
            );
          }()
        else
          chapter,
    ];
    if (!changed) return job;
    return _persist(
      job.copyWith(
        chapters: chapters,
        updatedAt: _now(),
        completedOutputs: chapters
            .where((chapter) => chapter.status == 'completed')
            .map((chapter) => chapter.outputPath)
            .whereType<String>()
            .toList(),
      ),
    );
  }

  Future<LocalConversionJob> reconcileChapters(
    LocalConversionJob job,
    List<LocalConversionChapterSpec> chapters,
  ) async {
    final existingByIndex = {
      for (final chapter in job.chapters) chapter.index: chapter,
    };
    final reconciled = chapters.map((spec) {
      final existing = existingByIndex[spec.index];
      if (existing == null || existing.name != spec.name) {
        return LocalConversionChapter(index: spec.index, name: spec.name);
      }
      return existing;
    }).toList();
    final unchanged =
        job.chapters.length == reconciled.length &&
        List.generate(reconciled.length, (index) => index).every(
          (index) =>
              job.chapters[index].index == reconciled[index].index &&
              job.chapters[index].name == reconciled[index].name,
        );
    if (unchanged) return job;

    final status = reconciled.every((chapter) => chapter.status == 'completed')
        ? LocalConversionJobStatus.completed
        : reconciled.any((chapter) => chapter.status == 'failed')
        ? LocalConversionJobStatus.failed
        : reconciled.any((chapter) => chapter.status == 'running')
        ? LocalConversionJobStatus.running
        : LocalConversionJobStatus.pending;
    return _persist(
      job.copyWith(
        chapters: reconciled,
        status: status,
        updatedAt: _now(),
        completedOutputs: reconciled
            .where((chapter) => chapter.status == 'completed')
            .map((chapter) => chapter.outputPath)
            .whereType<String>()
            .toList(),
      ),
    );
  }

  List<int> pendingChapterIndices(LocalConversionJob job) => job.chapters
      .where((c) => c.status == 'pending')
      .map((c) => c.index)
      .toList();

  Future<LocalConversionJob> markChapterRunning(
    LocalConversionJob job,
    int index,
  ) => _updateChapter(
    job,
    index,
    (c, now) => c.copyWith(status: 'running', updatedAt: now, clearError: true),
    status: LocalConversionJobStatus.running,
  );

  Future<LocalConversionJob> completeChapter(
    LocalConversionJob job,
    int index,
    String outputPath, {
    List<TtsSelection> usedSelections = const [],
    bool fallbackUsed = false,
    int textOffset = 0,
  }) => _updateChapter(
    job,
    index,
    (c, now) => c.copyWith(
      status: 'completed',
      usedSelections: usedSelections,
      fallbackUsed: fallbackUsed,
      textOffset: textOffset,
      outputPath: outputPath,
      updatedAt: now,
      clearError: true,
    ),
    status:
        job.chapters.every((c) => c.index == index || c.status == 'completed')
        ? LocalConversionJobStatus.completed
        : LocalConversionJobStatus.running,
    outputPath: outputPath,
  );

  Future<LocalConversionJob> failChapter(
    LocalConversionJob job,
    int index,
    String error,
  ) => _updateChapter(
    job,
    index,
    (c, now) => c.copyWith(status: 'failed', error: error, updatedAt: now),
    status: LocalConversionJobStatus.failed,
    error: error,
  );

  Future<LocalConversionJob> retryChapter(LocalConversionJob job, int index) =>
      _updateChapter(
        job,
        index,
        (c, now) =>
            c.copyWith(status: 'pending', updatedAt: now, clearError: true),
        status: LocalConversionJobStatus.pending,
        clearError: true,
      );

  /// Gives a job the options it is now run with. Audio made with another punctuation
  /// narration (dashes, colons, quotes, parentheses) is not what the listener asked for any
  /// more, so its chapters are made again; every other change keeps the ready audio.
  Future<LocalConversionJob> applyOptions(
    LocalConversionJob job,
    String optionsJson,
  ) async {
    final previous = job.conversionOptionsJson;
    if (previous == optionsJson) return job;
    final redo = previous != null && _punctuation(previous) != _punctuation(optionsJson);
    final now = _now();
    return _persist(
      job.copyWith(
        conversionOptionsJson: optionsJson,
        updatedAt: now,
        status: redo ? LocalConversionJobStatus.pending : null,
        completedOutputs: redo ? const [] : null,
        chapters: redo
            ? [
                for (final chapter in job.chapters)
                  chapter.status == 'completed'
                      ? chapter.copyWith(
                          status: 'pending',
                          clearOutputPath: true,
                          updatedAt: now,
                        )
                      : chapter,
              ]
            : null,
      ),
    );
  }

  static String _punctuation(String optionsJson) {
    final options = jsonDecode(optionsJson);
    final preferences = options is Map ? options['tts_preferences'] : null;
    final narration = preferences is Map ? preferences['punctuation_narration'] : null;
    return jsonEncode(narration ?? const PunctuationNarration().toJson());
  }

  Future<LocalConversionJob> cancel(LocalConversionJob job) => _persist(
    job.copyWith(status: LocalConversionJobStatus.cancelled, updatedAt: _now()),
  );

  Future<LocalConversionJob> suspend(LocalConversionJob job) => _persist(
    job.copyWith(
      status: LocalConversionJobStatus.pending,
      updatedAt: _now(),
      lastActivityAt: _now(),
    ),
  );

  Future<LocalConversionJob> watchdog(LocalConversionJob job) async {
    final last = job.lastActivityAt ?? job.updatedAt;
    if (job.status != LocalConversionJobStatus.running ||
        _now().difference(last) < watchdogTimeout) {
      return job;
    }
    final index = job.currentChapterIndex;
    if (index == null) return job;
    return failChapter(
      job,
      index,
      'Conversion timed out after ${watchdogTimeout.inMinutes} minutes',
    );
  }

  Future<LocalConversionJob> _updateChapter(
    LocalConversionJob job,
    int index,
    LocalConversionChapter Function(LocalConversionChapter, DateTime) update, {
    required LocalConversionJobStatus status,
    String? outputPath,
    String? error,
    bool clearError = false,
  }) async {
    final now = _now();
    final chapters = job.chapters
        .map((c) => c.index == index ? update(c, now) : c)
        .toList();
    final outputs = [...job.completedOutputs];
    if (outputPath != null && !outputs.contains(outputPath)) {
      outputs.add(outputPath);
    }
    return _persist(
      job.copyWith(
        chapters: chapters,
        status: status,
        updatedAt: now,
        currentChapterIndex: index,
        completedOutputs: outputs,
        error: error,
        clearError: clearError,
        lastActivityAt: now,
      ),
    );
  }

  Future<LocalConversionJob> _persist(LocalConversionJob job) async {
    await store.save(job);
    return job;
  }
}
