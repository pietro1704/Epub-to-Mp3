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

/// The latest running progress line, or null before Rust reports one.
RunningProgress? runningProgressFromLog(String log) {
  final progress = RegExp(
    r'state=running chapter=(?:None|Some\((\d+)\)) '
    r'completed=(\d+) total=(\d+) percent=([\d.]+) ',
  );
  for (final line in log.split('\n').reversed) {
    final match = progress.firstMatch(line);
    if (match == null) continue;
    final total = int.parse(match.group(3)!);
    if (total == 0) continue;
    final chapter = match.group(1);
    return RunningProgress(
      completed: int.parse(match.group(2)!),
      total: total,
      fraction: ((double.tryParse(match.group(4)!) ?? 0) / 100).clamp(0, 0.99),
      chapterIndex: chapter == null ? null : int.parse(chapter),
    );
  }
  return null;
}
