import 'dart:typed_data';

import 'package:flutter_app/features/conversion/converter_core_json.dart';

import 'fake_chapter_range_contract.dart';

/// Stands in for the converter library in widget tests that only need a page placed on the
/// narration: pages are found literally, in order, comparing letters and digits only. The real
/// matching is converter-core's, covered by its own tests and the library-backed Dart tests.
class FakeConverterCoreJson implements ConverterCoreJson {
  static void install() => ConverterCoreJson.shared = FakeConverterCoreJson();

  /// Events the app sent to the on-device log: `(component, event, fields)`.
  final List<(String, String, Map<String, Object?>)> deviceLogEvents = [];
  String? deviceLogDirectory;

  @override
  bool deviceLogOpen(String directory, String client) {
    deviceLogDirectory = directory;
    return true;
  }

  @override
  bool deviceLogAppend(
    String component,
    String event,
    Map<String, Object?> fields,
  ) {
    deviceLogEvents.add((component, event, fields));
    return true;
  }

  @override
  bool deviceLogFlush() => true;

  @override
  Map<String, dynamic> libraryBookBackupExclusion(
    Map<String, dynamic> request,
  ) {
    final metadata = Map<String, dynamic>.from(request['metadata'] as Map);
    final update = request['excludedFromBackup'] as bool?;
    if (update == true) metadata['excludedFromBackup'] = true;
    if (update == false) metadata.remove('excludedFromBackup');
    return {
      'metadata': metadata,
      'excludedFromBackup': metadata['excludedFromBackup'] ?? false,
    };
  }

  /// No restore plan: the rule is converter-core's, tested in Rust.
  @override
  Map<String, dynamic>? libraryRestorePlan(Map<String, dynamic> request) =>
      null;

  @override
  List<Map<String, dynamic>>? speechAlignment(Uint8List tag) => null;

  @override
  ChunkAnchor? chunkAnchor(Uint8List tag) => null;

  @override
  NarrationTimeline? narrationTimeline(Uint8List tag) => null;

  /// No resume rewind: the rule is converter-core's, tested in Rust and with the real library.
  @override
  Map<String, dynamic>? playbackResumeRewind(Map<String, dynamic> request) =>
      null;

  @override
  Map<String, dynamic>? playbackResumeRewindOptions() => null;

  /// The leaf rule is converter-core's, tested in Rust; tests script the reply here.
  Map<String, dynamic>? Function(Map<String, dynamic> request)?
  nowPlayingLeafReply;

  @override
  Map<String, dynamic>? nowPlayingLeaf(Map<String, dynamic> request) =>
      nowPlayingLeafReply?.call(request);

  /// No auto start: the rule is converter-core's, tested in Rust and with the real library.
  @override
  Map<String, dynamic>? playbackAutoStart(Map<String, dynamic> request) => null;

  /// The chapter range contract of converter-core, as a test double.
  @override
  Map<String, dynamic>? chapterRange(Map<String, dynamic> request) =>
      fakeChapterRangeContract(request);

  @override
  Map<String, dynamic>? playbackAutoStartOptions() => null;

  /// Mirrors `converter_core::keep_screen_on`, tested in Rust.
  @override
  Map<String, dynamic>? keepScreenOn(Map<String, dynamic> request) => {
    'hold':
        request['enabled'] == true &&
        request['readerOpen'] == true &&
        request['foreground'] == true,
  };

  @override
  Map<String, dynamic>? keepScreenOnOptions() => {'defaultEnabled': false};

  /// Mirrors `converter_core::playing_book::is_playing`, tested in Rust.
  @override
  Map<String, dynamic>? playingBook(Map<String, dynamic> request) {
    String? id(Object? value) {
      final text = (value as String?)?.trim();
      return text == null || text.isEmpty ? null : text;
    }

    final playing = id(request['playingBookId']);
    return {'isPlaying': playing != null && playing == id(request['bookId'])};
  }

  /// Mirrors `converter_core::reading_position::decide_save`, whose rules are tested in Rust.
  @override
  Map<String, dynamic>? readingPositionDecideSave(
    Map<String, dynamic> request,
  ) {
    final chapter = (request['candidate'] as Map)['chapterIndex'] as int;
    final count = request['chapterCount'] as int?;
    if (request['restoreResolved'] != true) {
      return {'write': false, 'reason': 'restore-pending'};
    }
    if (chapter < 0 || (count != null && chapter >= count)) {
      return {'write': false, 'reason': 'out-of-range'};
    }
    return {'write': true, 'reason': 'accepted'};
  }

  /// Mirrors `converter_core::reading_position::restore_target`, whose rules are tested in Rust.
  @override
  Map<String, dynamic>? readingPositionRestoreTarget(
    Map<String, dynamic> request,
  ) {
    final count = request['chapterCount'] as int;
    if (count <= 0) return null;
    final saved = request['savedChapterIndex'] as int;
    final chapter = saved.clamp(0, count - 1);
    return {'chapterIndex': chapter, 'exact': chapter == saved};
  }

  /// Mirrors `converter_core::reading_position::opening_target` (1000-character rule), tested in Rust.
  @override
  Map<String, dynamic>? readingPositionOpeningTarget(
    Map<String, dynamic> request,
  ) {
    final chars = (request['chapterChars'] as List).cast<int>();
    if (chars.isEmpty) return null;
    var chapter =
        (request['savedChapterIndex'] as int?) ??
        (request['currentChapterIndex'] as int? ?? 0);
    if (request['savedChapterIndex'] == null && chapter == 0) {
      final first = chars.indexWhere((c) => c >= 1000);
      chapter = first < 0 ? 0 : first;
    }
    final clamped = chapter.clamp(0, chars.length - 1);
    return {'chapterIndex': clamped, 'exact': clamped == chapter};
  }

  /// Mirrors `converter_core::playback_resume::restore_target`, whose rules are tested in Rust.
  @override
  Map<String, dynamic>? playbackResumeRestoreTarget(
    Map<String, dynamic> request,
  ) {
    final queue = (request['queue'] as List).cast<Map>();
    int? position(int chapter) {
      final i = queue.indexWhere((q) => q['chapterIndex'] == chapter);
      return i < 0 ? null : i;
    }

    final saved = request['saved'] as Map?;
    if (saved == null) {
      if (queue.isEmpty) return null;
      final reader = request['readerChapterIndex'] as int?;
      return {
        'queueIndex': (reader == null ? null : position(reader)) ?? 0,
        'positionSeconds': 0.0,
        'exact': false,
      };
    }
    final offset = saved['textOffset'] as int? ?? 0;
    final same = queue.indexWhere(
      (q) =>
          q['chapterIndex'] == saved['chapterIndex'] &&
          (q['textOffset'] as int? ?? 0) == offset,
    );
    if (same >= 0) {
      final seconds = (saved['positionSeconds'] as num).toDouble();
      final known = seconds.isFinite && seconds >= 0;
      return {
        'queueIndex': same,
        'positionSeconds': known ? seconds : 0.0,
        'exact': known && saved['estimated'] != true,
      };
    }
    final other = position(saved['chapterIndex'] as int);
    return other == null
        ? null
        : {'queueIndex': other, 'positionSeconds': 0.0, 'exact': false};
  }

  /// Mirrors `converter_core::chapter_audio_state`, whose rules are tested in Rust.
  @override
  Map<String, dynamic> chapterAudioState(Map<String, dynamic> job) {
    final running = job['status'] == 'running';
    final states = <String, String>{};
    for (final chapter in (job['chapters'] as List).cast<Map>()) {
      final state = switch (chapter['status']) {
        'completed' when (chapter['outputPath'] as String? ?? '').isNotEmpty =>
          'ready',
        'running' when running => 'converting',
        'failed' => 'failed',
        _ => null,
      };
      if (state != null) states['${chapter['index']}'] = state;
    }
    Map<String, dynamic> row(String action, String? subtitle) => {
      'action': action,
      'subtitle': subtitle,
    };
    return {
      'chapters': states,
      'rows': {
        for (final entry in states.entries)
          entry.key: switch (entry.value) {
            'ready' => row('remove', 'downloaded'),
            'converting' => row('working', 'preparing'),
            _ => row('retry', 'failed'),
          },
      },
      'idleRow': row('download', null),
      'ready': states.values.where((s) => s == 'ready').length,
      'converting': running,
    };
  }

  @override
  Map<String, dynamic> chapterDownloads(Map<String, dynamic> request) =>
      throw UnimplementedError('Only the real library applies download events');

  @override
  Map<String, dynamic> conversionChapterProgress(
    Map<String, dynamic> request,
  ) => throw UnimplementedError('Only the real library folds chapter progress');

  /// Mirrors `converter_core::running_progress` (tested in Rust) for the progress widget tests.
  @override
  Map<String, dynamic>? runningProgress(String log) {
    final line = RegExp(
      r'state=running chapter=(?:None|Some\((\d+)\)) completed=(\d+) total=(\d+) percent=([\d.]+) ',
    );
    for (final text in log.split('\n').reversed) {
      final match = line.firstMatch(text);
      if (match == null || match.group(3) == '0') continue;
      return {
        'completed': int.parse(match.group(2)!),
        'total': int.parse(match.group(3)!),
        'fraction': (double.parse(match.group(4)!) / 100).clamp(0, 0.99),
        if (match.group(1) != null) 'chapterIndex': int.parse(match.group(1)!),
      };
    }
    return null;
  }

  @override
  String? epubDownloadRejection(String path) =>
      throw UnimplementedError('Only the real library checks downloaded EPUBs');

  @override
  Map<String, dynamic> playbackSpeedRead(Map<String, dynamic> request) =>
      throw UnimplementedError('Only the real library resolves the book speed');

  @override
  Map<String, dynamic> playbackSpeedWrite(Map<String, dynamic> request) =>
      throw UnimplementedError('Only the real library writes the book speed');

  @override
  Map<String, dynamic>? readerBook(String path) => null;

  @override
  Map<String, dynamic>? readerScrollPlan(Map<String, dynamic> request) =>
      throw UnimplementedError('Only the real library plans continuous scroll');

  @override
  Map<String, dynamic> conversionQueue(Map<String, dynamic> request) =>
      throw UnimplementedError('Only the real library applies queue events');

  /// Keeps the given order and gives no read dates: only the real library decides them.
  @override
  Map<String, dynamic> libraryRecentOrder(Map<String, dynamic> request) => {
    'ids': [
      for (final book in (request['books'] as List).cast<Map>()) book['id'],
    ],
    'lastReadAt': const <String, Object>{},
  };

  /// Mirrors `converter_core::chapter_duration` for host tests without `libconverter_ffi`.
  @override
  Map<String, dynamic> chapterDurationEstimates(Map<String, dynamic> request) {
    final seconds = <double>[];
    final byIndex = <String, double>{};
    for (final chapter in (request['chapters'] as List).cast<Map>()) {
      final offset = (chapter['textOffset'] as int? ?? 0).clamp(0, 1 << 30);
      final text = chapter['text'] as String?;
      double estimate;
      if (text != null) {
        final slice = offset <= 0
            ? text
            : String.fromCharCodes(text.runes.skip(offset));
        final words = slice.trim().isEmpty
            ? 0
            : slice.trim().split(RegExp(r'\s+')).length;
        estimate = words == 0 ? 0.0 : words / 200.0 * 60.0;
      } else if (chapter['words'] case final int words) {
        estimate = words == 0 ? 0.0 : words / 200.0 * 60.0;
      } else {
        final chars = chapter['chars'] as int? ?? 0;
        final remaining = chars > offset ? chars - offset : 0;
        estimate = remaining == 0 ? 0.0 : remaining / 15.0;
      }
      seconds.add(estimate);
      final index = chapter['index'];
      if (index is int) byIndex['$index'] = estimate;
    }
    return {'seconds': seconds, 'byIndex': byIndex};
  }

  @override
  int? libraryReadingProgressPercent(
    int index,
    int total,
    int offset,
    int length,
  ) {
    if (index < 0 || index >= total) return null;
    final fraction = length > 0 ? offset.clamp(0, length) / length : 0;
    return ((index + fraction) * 100 / total).floor();
  }

  @override
  Map<String, dynamic> pdfReadingMap(Map<String, dynamic> request) {
    final chapters = (request['chapters'] as List).cast<Map>();
    final texts = (request['pageTexts'] as List).cast<String>();
    final keep = RegExp(r'[\p{L}\p{N}]', unicode: true);
    // Letters and digits with their UTF-16 offset in the source and their scalar index.
    List<(String, int, int)> fold(String text) {
      final result = <(String, int, int)>[];
      var offset = 0, scalar = 0;
      for (final rune in text.runes) {
        final shown = String.fromCharCode(rune);
        if (keep.hasMatch(shown)) {
          result.add((shown.toLowerCase(), offset, scalar));
        }
        offset += shown.length;
        scalar++;
      }
      return result;
    }

    int? start(Map chapter) {
      final path = chapter['sourcePath'] as String;
      final number = path.startsWith('page-')
          ? int.tryParse(path.substring(5))
          : null;
      return number == null || number < 1 ? null : number - 1;
    }

    final pages = <Map<String, dynamic>>[];
    for (var index = 0; index < chapters.length; index++) {
      final first = start(chapters[index]);
      if (first == null || first >= texts.length) continue;
      var end = texts.length;
      if (index + 1 < chapters.length) end = start(chapters[index + 1]) ?? end;
      final text = chapters[index]['text'] as String;
      final canonical = fold(text);
      final joined = canonical.map((unit) => unit.$1).join();
      var cursor = 0;
      for (var page = first; page < end && page < texts.length; page++) {
        final shown = fold(texts[page]);
        if (shown.isEmpty) continue;
        final at = joined.indexOf(shown.map((unit) => unit.$1).join(), cursor);
        if (at < 0) continue;
        pages.add({
          'page': page,
          'chapterIndex': index,
          'chapterLength': text.runes.length,
          'runs': [
            for (var i = 0; i < shown.length; i++)
              [shown[i].$2, canonical[at + i].$2, canonical[at + i].$3, 1],
          ],
        });
        cursor = at + shown.length;
      }
    }
    return {
      'pages': pages,
      'textlessPages': [
        for (var page = 0; page < texts.length; page++)
          if (fold(texts[page]).isEmpty) page,
      ],
    };
  }

  /// Approximates `converter_core::sentence_spans::sentence_timing` for widget tests:
  /// splits after `.?!` followed by whitespace or the end, weighs sentences by scalars.
  /// The exact rules (hard wraps, page-number artifacts, graphemes) are converter-core's,
  /// pinned by the shared `sentenceTiming` contract and the library-backed Dart test.
  @override
  Map<String, dynamic>? sentenceTiming(Map<String, dynamic> request) {
    final chapter = request['chapterIndex'] as int;
    final runes = (request['text'] as String).runes.toList();
    bool isBreak(int rune) =>
        rune == 0x20 || rune == 0x09 || rune == 0x0A || rune == 0x0D;
    final spans = <Map<String, Object>>[];
    void add(int start, int end) {
      final text = String.fromCharCodes(runes.sublist(start, end)).trim();
      if (text.isEmpty) return;
      spans.add({
        'id': '$chapter:${spans.length}',
        'text': text,
        'startChar': start,
        'endChar': end,
      });
    }

    var start = 0;
    var i = 0;
    while (i < runes.length) {
      final terminator =
          runes[i] == 0x2E || runes[i] == 0x3F || runes[i] == 0x21;
      if (terminator && (i + 1 == runes.length || isBreak(runes[i + 1]))) {
        add(start, i + 1);
        i++;
        while (i < runes.length && isBreak(runes[i])) {
          i++;
        }
        start = i;
        continue;
      }
      i++;
    }
    if (start < runes.length) add(start, runes.length);
    final textOffset = request['textOffset'] as int? ?? 0;
    if (textOffset > 0) {
      spans.removeWhere((span) => (span['endChar'] as int) <= textOffset);
    }
    if (spans.isEmpty) {
      return {'source': 'empty', 'spans': spans, 'timing': const []};
    }

    final segments = (request['segments'] as List? ?? const []).cast<Map>();
    if (segments.isNotEmpty &&
        segments.every(
          (segment) => segment['startMs'] != null && segment['endMs'] != null,
        )) {
      final ordered =
          [for (var i = 0; i < segments.length; i++) (i, segments[i])]..sort(
            (a, b) =>
                (a.$2['startMs'] as int).compareTo(b.$2['startMs'] as int),
          );
      return {
        'source': 'segments',
        'spans': spans,
        'timing': [
          for (var position = 0; position < ordered.length; position++)
            () {
              final (index, segment) = ordered[position];
              final id = segment['id'] as String? ?? '$chapter:$index';
              final text = (segment['text'] as String).trim();
              final match = spans.where((span) {
                final spanText = span['text'] as String;
                return text.isNotEmpty &&
                    (spanText.contains(text) || text.contains(spanText));
              }).firstOrNull;
              return {
                'id': id,
                'startMs': segment['startMs'],
                'endMs': segment['endMs'],
                'sentenceId':
                    match?['id'] ??
                    (position < spans.length ? spans[position]['id'] : id),
              };
            }(),
        ],
      };
    }

    int weight(Map span) {
      final length = (span['text'] as String).runes.length;
      return length < 1 ? 1 : length;
    }

    final total = spans.fold<int>(0, (sum, span) => sum + weight(span));
    final duration = (request['durationSeconds'] as num? ?? 0).toDouble();
    final wpm = ((request['wpm'] as int?) ?? 200).clamp(60, 1 << 31);
    final totalMs = duration > 0 ? duration * 1000 : total / 5.0 / wpm * 60000;
    var cursor = 0.0;
    return {
      'source': 'wpmEstimate',
      'spans': spans,
      'timing': [
        for (final span in spans)
          () {
            final length = totalMs * weight(span) / total;
            final entry = {
              'id': span['id'],
              'startMs': cursor.round(),
              'endMs': (cursor + length).round(),
              'sentenceId': span['id'],
            };
            cursor += length;
            return entry;
          }(),
      ],
    };
  }

  /// Mirrors `converter_core::playback_clock::clock_seconds`, tested in Rust and by the shared
  /// `playbackClock` contract with the real library.
  @override
  double playbackClockSeconds(double audioSeconds, double speed) =>
      audioSeconds / (speed.isFinite && speed > 0 ? speed : 1);

  /// Mirrors `converter_core::narration_pairing::follow_target`, tested in Rust and by the
  /// shared `followPairing` contract with the real library.
  @override
  int? followTargetPage({
    required bool suspended,
    required int shown,
    required int? narrated,
    required bool follow,
  }) {
    if (narrated == null || narrated == shown) return null;
    return follow && !suspended ? narrated : null;
  }
}
