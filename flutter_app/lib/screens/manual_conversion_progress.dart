import 'package:flutter/material.dart';

import '../services/conversion/ready_chapters.dart';
import '../services/conversion/running_progress_log.dart';

import '../l10n/app_localizations.dart';

class ManualConversionProgress extends StatelessWidget {
  const ManualConversionProgress({
    super.key,
    required this.submitting,
    required this.jobId,
    required this.historyError,
    required this.error,
    required this.onRetry,
    this.log,
    this.readyChapters = const [],
    this.onPlayChapter,
  });

  /// Chapters converter-core reports playable while the conversion keeps running.
  final List<ReadyChapter> readyChapters;
  final void Function(String audioPath)? onPlayChapter;

  /// The running job's `conversion.log`.
  final String? log;

  final bool submitting;
  final String? jobId;
  final String? historyError;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final progress = log == null ? null : runningProgressFromLog(log!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (submitting) LinearProgressIndicator(value: progress?.fraction),
        if (submitting && progress != null) ...[
          const SizedBox(height: 8),
          Text(t.manualChapterProgress(progress.completed, progress.total)),
          if (progress.chapterIndex != null &&
              progress.completed < progress.total)
            Text(t.manualCurrentChapter(progress.chapterIndex! + 1)),
        ],
        if (submitting && onPlayChapter != null)
          for (final chapter in readyChapters)
            if (chapter.audioPath != null)
              ListTile(
                key: Key('ready-chapter-${chapter.index}'),
                dense: true,
                title: Text(chapter.title),
                trailing: IconButton(
                  key: Key('play-chapter-${chapter.index}'),
                  tooltip: t.manualPlayChapter(chapter.index + 1),
                  icon: const Icon(Icons.play_arrow),
                  onPressed: () => onPlayChapter!(chapter.audioPath!),
                ),
              ),
        if (jobId != null) ...[
          const SizedBox(height: 12),
          Text(jobId!, key: const Key('conversion-job-id')),
        ],
        if (historyError != null)
          ListTile(
            leading: const Icon(Icons.warning_amber_outlined),
            title: Text(t.conversionHistorySaveWarning(historyError!)),
          ),
        if (error != null) ...[
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ],
    );
  }
}
