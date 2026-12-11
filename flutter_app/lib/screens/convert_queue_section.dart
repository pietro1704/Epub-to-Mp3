import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../state/conversion_queue.dart';
import 'convert_queue_row.dart';

/// Renders the Rust-owned conversion queue: active job, reorderable waiting jobs,
/// and finished history.
class ConvertQueueSection extends StatelessWidget {
  const ConvertQueueSection({
    super.key,
    required this.queue,
    required this.onMove,
    required this.onPause,
    required this.onResume,
    required this.onRemove,
  });

  final ConversionQueueState queue;
  final void Function(String id, int to) onMove;
  final void Function(String id) onPause;
  final void Function(String id) onResume;
  final void Function(String id) onRemove;

  @override
  Widget build(BuildContext context) {
    if (queue.rows.isEmpty) return const SizedBox.shrink();
    final t = AppLocalizations.of(context)!;
    final running = queue.runningRow;
    final waiting = queue.waitingRows;
    final finished = queue.finishedRows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text(t.convertHistory, style: Theme.of(context).textTheme.titleMedium),
        if (running != null)
          ConvertQueueRow(
            key: ValueKey('queue-${running['id']}'),
            entry: running,
            onPause: () => onPause(running['id'] as String),
          ),
        if (waiting.isNotEmpty)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: waiting.length,
            onReorderItem: (oldIndex, newIndex) {
              onMove(waiting[oldIndex]['id'] as String, newIndex);
            },
            itemBuilder: (context, index) {
              final entry = waiting[index];
              final id = entry['id'] as String;
              final state = entry['state'] as String;
              return ConvertQueueRow(
                key: ValueKey('queue-$id'),
                entry: entry,
                reorderIndex: index,
                onPause: state == 'queued' ? () => onPause(id) : null,
                onResume: state == 'paused' ? () => onResume(id) : null,
                onRemove: () => onRemove(id),
              );
            },
          ),
        for (final entry in finished)
          ConvertQueueRow(
            key: ValueKey('queue-${entry['id']}'),
            entry: entry,
            onRemove: () => onRemove(entry['id'] as String),
          ),
      ],
    );
  }
}
