import 'package:flutter/material.dart';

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
  });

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
