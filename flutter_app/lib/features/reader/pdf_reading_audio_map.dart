import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show TextRange;

import 'package:flutter/foundation.dart' show compute;
import 'package:pdfrx/pdfrx.dart';

import '../playback/measured_speech_alignment.dart';
import '../../models/ebook_fulltext.dart';
import '../../models/reader_listening_position.dart';
import '../../services/conversion/converter_core_json.dart';
import '../../services/playback/audio_player_interface.dart';
import 'narration_switch_policy.dart';

/// A place on the Rust narration axis: the chapter's position in the book and a Unicode-scalar
/// offset inside its text.
class PdfNarrationAnchor {
  const PdfNarrationAnchor(this.chapterPosition, this.scalarOffset);
  final int chapterPosition;
  final int scalarOffset;
}

/// The estimated sentence position plus a measured word in the same chapter.
class PdfNarrationPosition extends ReaderListeningPosition {
  const PdfNarrationPosition(super.chapterIndex, super.textOffset, this.word);

  /// UTF-16 offsets in the normalized chapter text.
  final TextRange word;
}

class _Page {
  _Page(this.chapterPosition, this.displayOffsets, this.scalarOffsets);
  final int chapterPosition;
  final List<int> displayOffsets;
  final List<int> scalarOffsets;

  late final int firstScalar = scalarOffsets.reduce(math.min);
  late final int lastScalar = scalarOffsets.reduce(math.max);
}

/// Places the pages of a PDF on the narration axis of the shared Rust chapters (a chapter's
/// `sourcePath` is `page-N`, its first page). Matching is literal and ordered across pages, so a
/// repeated paragraph cannot resolve to an earlier occurrence; an unmatched page fails closed.
/// Mirrors the Apple `PDFReadingAudioMap`.
class PdfReadingAudioMap {
  PdfReadingAudioMap(
    this.chapters,
    List<String> pageTexts, {
    this.skippedPages = 0,
  }) {
    final placed = ConverterCoreJson.shared.pdfReadingMap({
      'chapters': [
        for (final chapter in chapters)
          {'sourcePath': chapter.sourcePath ?? '', 'text': chapter.text},
      ],
      'pageTexts': pageTexts,
    });
    final lengths = <int, int>{};
    final matched = <int>{};
    for (final entry in placed['pages'] as List) {
      final page = entry as Map;
      final runs = [
        for (final run in page['runs'] as List) (run as List).cast<int>(),
      ];
      final display = <int>[], scalars = <int>[];
      for (final run in runs) {
        for (var i = 0; i < run[3]; i++) {
          display.add(run[0] + i);
          scalars.add(run[2] + i);
        }
      }
      final number = page['page'] as int;
      final position = page['chapterIndex'] as int;
      _pages[number] = _Page(position, display, scalars);
      lengths[position] = page['chapterLength'] as int;
      matched.add(number);
    }
    _textless.addAll((placed['textlessPages'] as List).cast<int>());
    // Pages without a text layer: their narration (OCR) sits between the neighbouring pages.
    for (var position = 0; position < chapters.length; position++) {
      final start = _startPage(chapters[position]);
      if (start == null || start >= pageTexts.length) continue;
      var end = pageTexts.length;
      for (var next = position + 1; next < chapters.length; next++) {
        final nextStart = _startPage(chapters[next]);
        if (nextStart != null) {
          end = nextStart.clamp(0, pageTexts.length);
          break;
        }
      }
      final runes = chapters[position].text.runes.toList();
      var cursor = 0;
      final pending = <int>[];
      void placePending(int upTo) {
        final gap = upTo - cursor;
        // A gap with no narration is a blank page: it stays unmapped and listening passes over it.
        if (pending.isNotEmpty && gap >= _minimumGap) {
          for (var i = 0; i < pending.length; i++) {
            _pages[pending[i]] = _Page(
              position,
              [0],
              [cursor + gap * i ~/ pending.length],
            );
          }
        }
        pending.clear();
      }

      for (var page = start; page < end; page++) {
        if (matched.contains(page)) {
          final mapped = _pages[page]!;
          placePending(mapped.scalarOffsets.first);
          cursor = _nextLetter(runes, mapped.scalarOffsets.last + 1);
        } else if (_textless.contains(page)) {
          pending.add(page);
        }
      }
      placePending(lengths[position] ?? runes.length);
    }
  }

  static final _keep = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// The first scalar at or after [from] that is a letter or a digit, or the text length.
  static int _nextLetter(List<int> runes, int from) {
    var at = from;
    while (at < runes.length &&
        !_keep.hasMatch(String.fromCharCode(runes[at]))) {
      at++;
    }
    return at;
  }

  /// Narration between two text pages shorter than this is no scanned page.
  static const _minimumGap = 8;

  final List<FulltextChapter> chapters;
  final int skippedPages;
  final Map<int, _Page> _pages = {};
  final Set<int> _textless = {};

  // Following asks for these on every audio position, so they are computed once.
  late final List<int> _pageNumbers = _pages.keys.toList()..sort();
  final Map<int, List<int>> _chapterScalars = {};

  /// The Unicode scalars of the chapter at [chapterPosition].
  List<int> scalarsOf(int chapterPosition) => _chapterScalars.putIfAbsent(
    chapterPosition,
    () => chapters[chapterPosition].text.runes.toList(growable: false),
  );

  static int? _startPage(FulltextChapter chapter) {
    final path = chapter.sourcePath;
    if (path == null || !path.startsWith('page-')) return null;
    final number = int.tryParse(path.substring(5));
    return number == null || number < 1 ? null : number - 1;
  }

  /// The narration position of [character] (a UTF-16 offset in the page text), or null when the
  /// page does not match the narration.
  PdfNarrationAnchor? anchor(int page, {int character = 0}) {
    final mapped = _pages[page];
    if (mapped == null || mapped.displayOffsets.isEmpty) return null;
    // The nearest glyph at or after the touch; page order may differ from narration order.
    final from = character < 0 ? 0 : character;
    var index = -1;
    for (var i = 0; i < mapped.displayOffsets.length; i++) {
      final offset = mapped.displayOffsets[i];
      if (offset >= from &&
          (index < 0 || offset < mapped.displayOffsets[index])) {
        index = i;
      }
    }
    if (index < 0) index = mapped.displayOffsets.length - 1;
    return PdfNarrationAnchor(
      mapped.chapterPosition,
      mapped.scalarOffsets[index],
    );
  }

  /// Where "listen" starts for the page on screen: text-less pages are passed over, while a page
  /// whose text does not match the narration still fails closed.
  PdfNarrationAnchor? playbackAnchor(int page, {int character = 0}) {
    var target = page;
    // An OCR-read page starts on itself; only a blank page is passed over.
    while (!_pages.containsKey(target) && _textless.contains(target)) {
      target++;
    }
    return anchor(target, character: target == page ? character : 0);
  }

  /// The page holding narration offset [scalarOffset] of the chapter at [chapterPosition].
  int? pageAt({required int chapterPosition, required int scalarOffset}) {
    int? last;
    for (final page in _pageNumbers) {
      final mapped = _pages[page]!;
      if (mapped.chapterPosition != chapterPosition) continue;
      if (mapped.scalarOffsets.isEmpty) {
        last = page;
        continue;
      }
      if (mapped.lastScalar >= scalarOffset) {
        return page;
      }
      last = page;
    }
    return last;
  }

  /// The page and the characters of its text (UTF-16 offsets, end exclusive) that narration scalars
  /// [start]..[end) of the chapter at [chapterPosition] are shown as, or null when no mapped page
  /// carries them.
  ({int page, int start, int end})? displayRange({
    required int chapterPosition,
    required int start,
    required int end,
  }) {
    if (end <= start) return null;
    for (final page in _pageNumbers) {
      final mapped = _pages[page]!;
      if (mapped.chapterPosition != chapterPosition ||
          mapped.scalarOffsets.isEmpty ||
          mapped.lastScalar < start ||
          mapped.firstScalar >= end) {
        continue;
      }
      final inside = [
        for (var i = 0; i < mapped.scalarOffsets.length; i++)
          if (mapped.scalarOffsets[i] >= start && mapped.scalarOffsets[i] < end)
            i,
      ];
      if (inside.isEmpty) continue;
      return (
        page: page,
        start: inside.map((i) => mapped.displayOffsets[i]).reduce(math.min),
        end: inside.map((i) => mapped.displayOffsets[i]).reduce(math.max) + 1,
      );
    }
    return null;
  }

  /// Places a measured word from the speech alignment on the rendered PDF.
  ({int page, int start, int end})? displayWord(PdfNarrationPosition position) {
    final chapter = chapters[position.chapterIndex].text;
    final word = position.word;
    if (!word.isValid || !word.isNormalized || word.end > chapter.length) {
      return null;
    }
    final start = chapter.substring(0, word.start).runes.length;
    final placed = displayRange(
      chapterPosition: position.chapterIndex,
      start: start,
      end: start + chapter.substring(word.start, word.end).runes.length,
    );
    // A textless page's synthetic anchor locates the page, not its words.
    return placed == null || _textless.contains(placed.page) ? null : placed;
  }
}

/// Places [pageTexts] on the narration of [chapters] for the reader.
Future<PdfReadingAudioMap> buildPdfReadingAudioMap(
  List<FulltextChapter> chapters,
  List<String> pageTexts, {
  int skippedPages = 0,
}) => compute(_buildMap, (chapters, pageTexts, skippedPages));

PdfReadingAudioMap _buildMap(
  (List<FulltextChapter>, List<String>, int) input,
) => PdfReadingAudioMap(input.$1, input.$2, skippedPages: input.$3);

/// Reads the text of every page of the PDF at [path].
Future<List<String>> readPdfPageTexts(String path) async {
  final document = await PdfDocument.openFile(path);
  try {
    final texts = <String>[];
    for (final page in document.pages) {
      texts.add((await page.loadText())?.fullText ?? '');
    }
    return texts;
  } finally {
    await document.dispose();
  }
}

/// Places the page texts on the narration of the parsed book; null while the
/// book has not been parsed.
Future<PdfReadingAudioMap?> loadPdfReadingAudioMap({
  required Future<EbookFulltext?> Function() readBook,
  required Future<List<String>> Function() readPageTexts,
  Future<PdfReadingAudioMap> Function(
    List<FulltextChapter> chapters,
    List<String> pageTexts, {
    int skippedPages,
  })
  build = buildPdfReadingAudioMap,
}) async {
  // Both reads are slow on a long book, so they run together.
  final pageTexts = readPageTexts()..ignore();
  final book = await readBook();
  if (book == null) return null;
  return build(book.chapters, await pageTexts, skippedPages: book.skippedPages);
}

/// Where this book's audio is, as source positions the PDF reader can place on a page.
Stream<ReaderListeningPosition> pdfNarrationPositions(
  AudioPlayerInterface player,
  String bookId,
  List<FulltextChapter> chapters,
) => player.position
    .map((_) => _narrationPosition(player, bookId, chapters))
    .where((position) => position != null)
    .cast<ReaderListeningPosition>();

/// Like [pdfNarrationPositions], but reads the parsed book on demand: a PDF opened
/// before its text is parsed starts following as soon as the book is there.
Stream<ReaderListeningPosition> pdfFollowPositions(
  AudioPlayerInterface player,
  String bookId,
  Future<EbookFulltext?> Function() readBook, {
  Future<MeasuredSpeechAlignment> Function(Uri) readAlignment =
      MeasuredSpeechAlignment.read,
}) async* {
  List<FulltextChapter>? chapters;
  (Uri, int)? alignmentItem;
  var alignmentGeneration = 0;
  MeasuredSpeechAlignment? alignment;
  await for (final _ in player.position) {
    chapters ??= (await readBook())?.chapters;
    if (chapters == null) continue;
    final position = _narrationPosition(player, bookId, chapters);
    final audio = position == null ? null : player.currentAudioUri;
    final item = position != null && audio != null && audio.scheme == 'file'
        ? (audio, position.chapterIndex)
        : null;
    if (alignmentItem != item) {
      alignmentItem = item;
      alignment = null;
      final generation = ++alignmentGeneration;
      if (item != null) {
        // Keep following estimates while reading the tag. Only retain a read
        // for the same item, even if playback leaves and later returns to it.
        unawaited(
          readAlignment(item.$1).then(
            (loaded) {
              if (alignmentGeneration == generation) alignment = loaded;
            },
            onError: (Object _) {
              // Missing or unreadable metadata keeps sentence estimates.
            },
          ),
        );
      }
    }
    if (position == null) continue;
    final word = alignment?.rangeAt(
      player.positionSeconds,
      chapters[position.chapterIndex].text,
    );
    yield word == null
        ? position
        : PdfNarrationPosition(
            position.chapterIndex,
            position.textOffset,
            word,
          );
  }
}

ReaderListeningPosition? _narrationPosition(
  AudioPlayerInterface player,
  String bookId,
  List<FulltextChapter> chapters,
) {
  final playerIndex = player.currentIndexValue;
  if (playerIndex == null || player.currentBookId != bookId) return null;
  final queue = player.chapterIndexForPlayerIndex(playerIndex);
  if (queue < 0 || queue >= player.chapters.length) return null;
  final source = player.chapters[queue].index;
  if (source < 0 || source >= chapters.length) return null;
  return queuedAudioSentenceStart(
    chapter: chapters[source],
    position: source,
    audio: player.chapters[queue],
    seconds: player.positionSeconds,
    durationSeconds: player.durationSeconds,
    anchoredOffset: player.estimatedSourceOffsetAt(
      Duration(microseconds: (player.positionSeconds * 1e6).round()),
    ),
  );
}
