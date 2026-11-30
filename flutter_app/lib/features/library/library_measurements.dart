import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:pdfrx/pdfrx.dart';

/// The two library facts that need a file to be opened. Each answer is remembered
/// while the file keeps its size and modification time; a file that cannot be
/// measured answers null.
class LibraryMeasurements {
  final Map<String, int> _pages = {};
  final Map<String, double> _seconds = {};
  Future<void> _last = Future<void>.value();
  AudioPlayer? _probe;

  Future<int?> pageCount(String path) => _remember(_pages, path, () async {
    final document = await PdfDocument.openFile(path);
    try {
      final count = document.pages.length;
      return count > 0 ? count : null;
    } finally {
      await document.dispose();
    }
  });

  /// The summed length of [paths]; null when any of them cannot be measured,
  /// because a partial sum would understate the book.
  Future<double?> audioSeconds(List<String> paths) async {
    if (paths.isEmpty) return null;
    var total = 0.0;
    for (final path in paths) {
      final seconds = await _remember(_seconds, path, () => _oneAtATime(path));
      if (seconds == null) return null;
      total += seconds;
    }
    return total;
  }

  /// One probe player serves every card, so reads must not overlap.
  Future<double?> _oneAtATime(String path) {
    final result = _last.then((_) async {
      final duration = await (_probe ??= AudioPlayer()).setFilePath(path);
      return duration == null ? null : duration.inMilliseconds / 1000;
    });
    _last = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<T?> _remember<T extends Object>(
    Map<String, T> known,
    String path,
    Future<T?> Function() measure,
  ) async {
    try {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file) return null;
      final key = '$path|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
      final cached = known[key];
      if (cached != null) return cached;
      final value = await measure();
      if (value != null) known[key] = value;
      return value;
    } catch (error) {
      debugPrint('Library measurement unavailable: $error');
      return null;
    }
  }

  void dispose() => _probe?.dispose();
}

final libraryMeasurementsProvider = Provider<LibraryMeasurements>((ref) {
  final measurements = LibraryMeasurements();
  ref.onDispose(measurements.dispose);
  return measurements;
});
