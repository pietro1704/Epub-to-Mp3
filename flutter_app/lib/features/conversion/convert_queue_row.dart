import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

/// One row of the conversion queue/history; the running conversion is highlighted.
class ConvertQueueRow extends StatelessWidget {
  const ConvertQueueRow({
    super.key,
    required this.entry,
    this.reorderIndex,
    this.onPause,
    this.onResume,
    this.onRemove,
  });

  final Map<String, dynamic> entry;
  final int? reorderIndex;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final id = entry['id'] as String;
    final state = entry['state'] as String;
    final (icon, label) = switch (state) {
      'running' => (Icons.autorenew, t.convertQueueRunning),
      'paused' => (Icons.pause_circle_outline, t.convertQueuePaused),
      'completed' => (Icons.check_circle_outline, t.convertQueueDone),
      'failed' => (Icons.error_outline, t.convertQueueFailed),
      'cancelled' => (Icons.cancel_outlined, t.convertQueueCancelled),
      _ => (Icons.schedule, t.convertQueueWaiting),
    };
    final trailing = <Widget>[
      if (onPause != null)
        IconButton(
          key: ValueKey('queue-pause-$id'),
          tooltip: t.convertQueuePause,
          icon: const Icon(Icons.pause),
          onPressed: onPause,
        ),
      if (onResume != null)
        IconButton(
          key: ValueKey('queue-resume-$id'),
          tooltip: t.convertQueueResume,
          icon: const Icon(Icons.play_arrow),
          onPressed: onResume,
        ),
      if (onRemove != null)
        IconButton(
          key: ValueKey('queue-remove-$id'),
          tooltip: t.remove,
          icon: const Icon(Icons.close),
          onPressed: onRemove,
        ),
      if (reorderIndex != null)
        Tooltip(
          message: t.convertQueueReorder,
          child: ReorderableDragStartListener(
            index: reorderIndex!,
            child: Padding(
              key: ValueKey('queue-drag-$id'),
              padding: const EdgeInsets.all(8),
              child: const Icon(Icons.drag_handle),
            ),
          ),
        ),
    ];
    return ListTile(
      selected: state == 'running',
      selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: Icon(icon),
      title: Text(
        entry['title'] as String,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(label),
      trailing: trailing.isEmpty
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: trailing),
    );
  }
}
