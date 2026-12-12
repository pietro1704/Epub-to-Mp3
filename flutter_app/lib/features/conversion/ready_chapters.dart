import 'dart:convert';

/// A chapter of a running conversion as converter-core folds it; ready ones play while it runs.
class ReadyChapter {
  const ReadyChapter({
    required this.index,
    required this.title,
    required this.playable,
    this.audioPath,
  });
  final int index;
  final String title;
  final bool playable;
  final String? audioPath;
}

const _chapterPrefix = '[Rust] chapter-completed ';

/// The `chapter-completed` events (converter-core's request shape) the core appended to `conversion.log`.
List<Map<String, Object?>> chapterEventsFromLog(String log) => [
  for (final line in const LineSplitter().convert(log))
    if (line.startsWith(_chapterPrefix))
      ?_event(line.substring(_chapterPrefix.length)),
];

Map<String, Object?>? _event(String json) {
  try {
    final event = jsonDecode(json);
    if (event is! Map || event['chapterIndex'] is! int) return null;
    return {
      'kind': 'completed',
      'index': event['chapterIndex'],
      'title': event['chapterTitle'] ?? '',
      'audioPath': event['audioPath'],
    };
  } on FormatException {
    return null;
  }
}

/// The playable chapters of the running job. [fold] is `ConverterCoreJson.conversionChapterProgress`:
/// converter-core owns which chapters are ready, this only renders its answer.
List<ReadyChapter> readyChaptersFromLog(
  String log,
  Map<String, dynamic> Function(Map<String, dynamic>) fold,
) {
  final events = chapterEventsFromLog(log);
  if (events.isEmpty) return const [];
  final answer = fold({
    'status': 'running',
    'chapters': [
      for (final event in events)
        {'index': event['index'], 'title': event['title']},
    ],
    'events': events,
  });
  return [
    for (final chapter in (answer['chapters'] as List).cast<Map>())
      if (chapter['playable'] == true)
        ReadyChapter(
          index: chapter['index'] as int,
          title: chapter['title'] as String,
          playable: true,
          audioPath: chapter['audioPath'] as String?,
        ),
  ];
}
