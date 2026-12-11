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

/// The queue and history of manual conversions. Every rule (one running at a time, paused
/// skipping, reorder bounds, history order, caps) lives in `converter-core`; this only keeps
/// its answer and renders it.
class ConversionQueueState {
  const ConversionQueueState({
    this.entries = const [],
    this.order = const [],
    this.current,
    this.next,
    this.paused = 0,
  });

  /// The core's entries, handed back to it unchanged on the next event.
  final List<Map<String, dynamic>> entries;

  /// Entry ids in display order: running, then waiting, then finished (newest first).
  final List<String> order;

  /// The running entry id returned by `converter-core`.
  final String? current;

  /// The next queued entry id returned by `converter-core` (skips paused entries).
  final String? next;

  /// Number of paused entries returned by `converter-core`.
  final int paused;

  Map<String, dynamic>? entry(String id) {
    for (final entry in entries) {
      if (entry['id'] == id) return entry;
    }
    return null;
  }

  /// Execution attempt id of [id] (0 for legacy entries without an explicit attempt).
  int attemptOf(String id) => (entry(id)?['attempt'] as num?)?.toInt() ?? 0;

  List<Map<String, dynamic>> get rows => [
    for (final id in order)
      if (entry(id) != null) entry(id)!,
  ];

  Map<String, dynamic>? get runningRow =>
      current == null ? null : entry(current!);

  /// Waiting rows (queued or paused) in their Rust-maintained turn order.
  List<Map<String, dynamic>> get waitingRows => [
    for (final row in rows)
      if (row['state'] == 'queued' || row['state'] == 'paused') row,
  ];

  /// Finished rows (completed, failed or cancelled) in Rust history order.
  List<Map<String, dynamic>> get finishedRows => [
    for (final row in rows)
      if (row['state'] == 'completed' ||
          row['state'] == 'failed' ||
          row['state'] == 'cancelled')
        row,
  ];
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

  void progress(String id, double ratio, {int? attempt}) => _apply([
    {'type': 'progress', 'id': id, 'ratio': ratio, 'attempt': ?attempt},
  ]);

  void complete(String id, String jobId, {int? attempt}) => _apply([
    {'type': 'complete', 'id': id, 'job_id': jobId, 'attempt': ?attempt},
  ]);

  void fail(String id, String error, {int? attempt}) => _apply([
    {'type': 'fail', 'id': id, 'error': error, 'attempt': ?attempt},
  ]);

  void cancel(String id, {int? attempt}) => _apply([
    {'type': 'cancel', 'id': id, 'attempt': ?attempt},
  ]);

  void move(String id, int to) => _apply([
    {'type': 'move', 'id': id, 'to': to},
  ]);

  void pause(String id, {String? jobId}) => _apply([
    {
      'type': 'pause',
      'id': id,
      if (jobId != null && jobId.isNotEmpty) 'job_id': jobId,
    },
  ]);

  void resume(String id) => _apply([
    {'type': 'resume', 'id': id},
  ]);

  void remove(String id) => _apply([
    {'type': 'remove', 'id': id},
  ]);

  void clearFinished() => _apply([
    {'type': 'clear_finished'},
  ]);

  void recover() => _apply([
    {'type': 'recover'},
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
        current: summary['current'] as String?,
        next: summary['next'] as String?,
        paused: (summary['paused'] as num?)?.toInt() ?? 0,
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
