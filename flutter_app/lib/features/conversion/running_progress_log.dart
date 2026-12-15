import 'converter_core_json.dart';

/// Chapter progress the Rust core appends to a job's `conversion.log`.
class RunningProgress {
  const RunningProgress({
    required this.completed,
    required this.total,
    required this.fraction,
    this.chapterIndex,
  });
  final int completed;
  final int total;

  /// Never reaches 1: only the final result establishes completion.
  final double fraction;
  final int? chapterIndex;
}

/// The latest running progress of [log], as converter-core's `running_progress` reads it; null
/// before Rust reports one (or without the library). The log parsing and the 99% cap are Rust's.
RunningProgress? runningProgressFromLog(String log) {
  final answer = ConverterCoreJson.sharedIfAvailable?.runningProgress(log);
  if (answer == null) return null;
  return RunningProgress(
    completed: answer['completed'] as int,
    total: answer['total'] as int,
    fraction: (answer['fraction'] as num).toDouble(),
    chapterIndex: answer['chapterIndex'] as int?,
  );
}
