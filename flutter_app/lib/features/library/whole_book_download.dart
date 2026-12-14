import 'package:flutter_riverpod/legacy.dart';

import '../../services/audio_share.dart' show availableAudioPaths;
import '../conversion/converter_core_json.dart';
import '../conversion/local_conversion_job.dart';

/// The chapters the library's "Download whole book" keeps offline, as converter-core answers
/// (`chapter_downloads_json` `wholeBook`; the chapters still to convert are among them), or null
/// when core gives none (nothing converted yet) or is unavailable: the Convert screen then shows
/// the book and waits for the user. Dart holds no rule of its own here.
List<int>? wholeBookChapters(
  String bookId,
  LocalConversionHistory? history, {
  Map<String, dynamic> Function(Map<String, dynamic> request)? core,
}) {
  final jobs = [
    for (final job in history?.jobs ?? const <LocalConversionJob>[])
      if (job.bookId == bookId) job,
  ];
  if (jobs.isEmpty) return null;
  final converted = <int>{
    for (final job in jobs)
      for (final chapter in job.chapters)
        if (availableAudioPaths(job).contains(chapter.outputPath))
          chapter.index,
  }.toList()..sort();
  final total = jobs
      .map((job) => job.chapters.length)
      .reduce((a, b) => a > b ? a : b);
  try {
    final call = core ?? ConverterCoreJson.shared.chapterDownloads;
    final reply = call({
      'events': const <Object>[],
      'wholeBook': {'total': total, 'converted': converted},
    });
    final chapters = reply['wholeBook'];
    return chapters is List
        ? [for (final c in chapters) (c as num).toInt()]
        : null;
  } catch (_) {
    return null;
  }
}

/// The book id the reader should download whole as soon as it has loaded; the reader clears it.
final wholeBookDownloadRequestProvider = StateProvider<String?>((ref) => null);

/// A new whole-book job starts from the audio the book already has: chapters that an earlier job
/// (the Convert tab, a listen job) finished with the same voice options are marked completed, so
/// only the chapters converter-core still lists are synthesized.
Future<LocalConversionJob> adoptEarlierAudio(
  ConversionJobCoordinator coordinator,
  LocalConversionJob job,
  LocalConversionHistory history,
) => coordinator.adoptConverted(
  job,
  history.jobs.where((earlier) => earlier.bookId == job.bookId),
);
