import '../../models/ebook_fulltext.dart';
import '../../models/job_snapshot.dart';
import '../conversion/converter_core_json.dart';

/// The smallest contents entry being narrated, as converter-core resolves it: what the
/// media notification (and every other client's Now Playing) shows instead of the parent
/// chapter. Times are the entry's own, in seconds of the playing chapter audio.
class NarratedLeaf {
  const NarratedLeaf({
    required this.title,
    required this.number,
    required this.start,
    required this.duration,
    required this.elapsed,
  });

  final String title;
  final String number;

  /// Where the entry starts inside the chapter audio.
  final Duration start;
  final Duration duration;
  final Duration elapsed;

  static NarratedLeaf? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    Duration seconds(Object? value) =>
        Duration(milliseconds: ((value as num? ?? 0) * 1000).round());
    return NarratedLeaf(
      title: json['title'] as String? ?? '',
      number: json['number'] as String? ?? '',
      start: seconds(json['startSeconds']),
      duration: seconds(json['durationSeconds']),
      elapsed: seconds(json['elapsedSeconds']),
    );
  }
}

/// Asks converter-core which contents entry is narrated; the rule lives in Rust, this only
/// feeds it the book's contents list and the playing chapter's audio.
class NowPlayingLeafResolver {
  NowPlayingLeafResolver({required this.core, required this.loadFulltext});

  final ConverterCoreJson core;
  final Future<EbookFulltext?> Function(String bookId) loadFulltext;
  String? _bookId;
  EbookFulltext? _fulltext;

  /// Loads the contents list of [bookId] once, so [resolve] can stay synchronous.
  Future<void> prepare(String bookId) async {
    if (_bookId == bookId) return;
    _bookId = bookId;
    _fulltext = null;
    final fulltext = await loadFulltext(bookId);
    if (_bookId == bookId) _fulltext = fulltext;
  }

  /// The narrated entry of [chapter] at [positionSeconds], or null when the book has no
  /// contents list (or is not loaded yet), so callers keep the chapter's own title and times.
  NarratedLeaf? resolve({
    required String bookId,
    required ChapterProgress chapter,
    required double positionSeconds,
    required double durationSeconds,
  }) {
    final fulltext = _bookId == bookId ? _fulltext : null;
    final chars = chapter.chars;
    if (fulltext == null ||
        fulltext.toc.isEmpty ||
        chars == null ||
        chars <= 0) {
      return null;
    }
    final anchors = <String, Map<String, int>>{
      for (var i = 0; i < fulltext.chapters.length; i++)
        if (fulltext.chapters[i].anchors?.isNotEmpty ?? false)
          '${i + 1}': fulltext.chapters[i].anchors!,
    };
    return NarratedLeaf.fromJson(
      core.nowPlayingLeaf({
        'toc': [for (final entry in fulltext.toc) entry.toJson()],
        'anchors': anchors,
        // The reader contents list counts chapters from 1, the playback queue from 0.
        'chapterIndex': chapter.index + 1,
        'chapterTextLength': chars,
        'audioStartOffset': chapter.textOffset ?? 0,
        'positionSeconds': positionSeconds,
        'durationSeconds': durationSeconds,
      }),
    );
  }
}
