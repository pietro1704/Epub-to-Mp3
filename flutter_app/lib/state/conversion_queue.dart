import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../services/conversion/converter_core_json.dart';

/// Applies queue events in the Rust core: `{state?, events}` in, `{entries, summary}` out.
typedef ConversionQueueReducer =
    Map<String, dynamic> Function(Map<String, dynamic> request);

final conversionQueueReducerProvider = Provider<ConversionQueueReducer>(
  (ref) =>
      (request) => ConverterCoreJson.shared.conversionQueue(request),
);

/// The queue and history of manual conversions. Every rule (one running at a time, history
/// order, caps) lives in `converter-core`; this only keeps its answer and renders it.
class ConversionQueueState {
  const ConversionQueueState({this.entries = const [], this.order = const []});

  /// The core's entries, handed back to it unchanged on the next event.
  final List<Map<String, dynamic>> entries;

  /// Entry ids in display order: running, then waiting, then finished (newest first).
  final List<String> order;

  Map<String, dynamic>? entry(String id) {
    for (final entry in entries) {
      if (entry['id'] == id) return entry;
    }
    return null;
  }

  List<Map<String, dynamic>> get rows => [
    for (final id in order)
      if (entry(id) != null) entry(id)!,
  ];

  String? get current {
    for (final entry in entries) {
      if (entry['state'] == 'running') return entry['id'] as String;
    }
    return null;
  }

  /// The id the queue starts next, when nothing runs.
  String? get next {
    if (current != null) return null;
    for (final id in order) {
      if (entry(id)?['state'] == 'queued') return id;
    }
    return null;
  }
}

class ConversionQueueNotifier extends StateNotifier<ConversionQueueState> {
  ConversionQueueNotifier(this._reduce) : super(const ConversionQueueState());

  final ConversionQueueReducer _reduce;

  void add(String id, String title, String source) => _apply([
    {
      'type': 'add',
      'entry': {'id': id, 'title': title, 'source': source},
    },
  ]);

  void start(String id) => _apply([
    {'type': 'start', 'id': id},
  ]);

  void complete(String id, String jobId) => _apply([
    {'type': 'complete', 'id': id, 'job_id': jobId},
  ]);

  void fail(String id, String error) => _apply([
    {'type': 'fail', 'id': id, 'error': error},
  ]);

  void cancel(String id) => _apply([
    {'type': 'cancel', 'id': id},
  ]);

  void remove(String id) => _apply([
    {'type': 'remove', 'id': id},
  ]);

  void _apply(List<Map<String, dynamic>> events) {
    try {
      final answer = _reduce({
        'state': {'entries': state.entries},
        'events': events,
      });
      final summary = Map<String, dynamic>.from(answer['summary'] as Map);
      state = ConversionQueueState(
        entries: [
          for (final entry in answer['entries'] as List)
            Map<String, dynamic>.from(entry as Map),
        ],
        order: [for (final id in summary['order'] as List) id as String],
      );
    } on Object catch (error) {
      // The history is informative; a core that cannot be opened must not stop a conversion.
      debugPrint('Conversion queue unavailable: $error');
    }
  }
}

final conversionQueueProvider =
    StateNotifierProvider<ConversionQueueNotifier, ConversionQueueState>(
      (ref) => ConversionQueueNotifier(ref.watch(conversionQueueReducerProvider)),
    );
