import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

/// One row of the conversion history; the running conversion is highlighted.
class ConvertQueueRow extends StatelessWidget {
  const ConvertQueueRow({super.key, required this.entry, this.onRemove});

  final Map<String, dynamic> entry;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final state = entry['state'] as String;
    final (icon, label) = switch (state) {
      'running' => (Icons.autorenew, t.convertQueueRunning),
      'completed' => (Icons.check_circle_outline, t.convertQueueDone),
      'failed' => (Icons.error_outline, t.convertQueueFailed),
      'cancelled' => (Icons.cancel_outlined, t.convertQueueCancelled),
      _ => (Icons.schedule, t.convertQueueWaiting),
    };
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
      trailing: onRemove == null
          ? null
          : IconButton(
              tooltip: t.remove,
              icon: const Icon(Icons.close),
              onPressed: onRemove,
            ),
    );
  }
}
