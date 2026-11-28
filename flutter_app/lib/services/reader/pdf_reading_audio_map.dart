import 'dart:math' as math;

import 'package:pdfrx/pdfrx.dart';

import '../../models/ebook_fulltext.dart';
import '../../models/reader_listening_position.dart';
import '../playback/audio_player_interface.dart';
import 'narration_switch_policy.dart';

/// A place on the Rust narration axis: the chapter's position in the book and a Unicode-scalar
/// offset inside its text.
class PdfNarrationAnchor {
  const PdfNarrationAnchor(this.chapterPosition, this.scalarOffset);
  final int chapterPosition;
  final int scalarOffset;
}

class _Folded {
  _Folded(this.text, this.displayOffsets, this.scalarOffsets);
  final String text;

  /// Per folded unit: its UTF-16 offset in the source string.
  final List<int> displayOffsets;

  /// Per folded unit: its Unicode-scalar offset in the source string.
  final List<int> scalarOffsets;
}

class _Page {
  _Page(this.chapterPosition, this.displayOffsets, this.scalarOffsets);
  final int chapterPosition;
  final List<int> displayOffsets;
  final List<int> scalarOffsets;
}

/// Places the pages of a PDF on the narration axis of the shared Rust chapters (a chapter's
/// `sourcePath` is `page-N`, its first page). Matching is literal and ordered across pages, so a
/// repeated paragraph cannot resolve to an earlier occurrence; an unmatched page fails closed.
/// Mirrors the Apple `PDFReadingAudioMap`.
class PdfReadingAudioMap {
  PdfReadingAudioMap(this.chapters, List<String> pageTexts) {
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
      if (end <= start) continue;
      final canonical = _fold(chapters[position].text);
      var cursor = 0;
      // Pages without a text layer: their narration (OCR) sits between the neighbouring pages.
      final pending = <int>[];
      void placePending(int upTo) {
        final gap = upTo - cursor;
        // A gap with no narration is a blank page: it stays unmapped and listening passes over it.
        if (pending.isNotEmpty && gap >= _minimumGap) {
          for (var i = 0; i < pending.length; i++) {
            final unit = cursor + gap * i ~/ pending.length;
            _pages[pending[i]] = _Page(
              position,
              [0],
              [canonical.scalarOffsets[unit]],
            );
          }
        }
        pending.clear();
      }

      for (var page = start; page < end; page++) {
        if (_fold(pageTexts[page]).text.isEmpty) {
          pending.add(page);
          continue;
        }
        final found =
            _locate(pageTexts[page], canonical, cursor) ??
            _locateByLines(pageTexts[page], canonical, cursor);
        if (found == null) continue;
        placePending(found.$2.first);
        _pages[page] = _Page(
          position,
          found.$1,
          found.$2.map((unit) => canonical.scalarOffsets[unit]).toList(),
        );
        cursor = found.$2.last + 1;
      }
      placePending(canonical.text.length);
    }
    for (var page = 0; page < pageTexts.length; page++) {
      if (_fold(pageTexts[page]).text.isEmpty) _textless.add(page);
    }
  }

  /// Narration between two text pages shorter than this is no scanned page.
  static const _minimumGap = 8;

  final List<FulltextChapter> chapters;
  final Map<int, _Page> _pages = {};
  final Set<int> _textless = {};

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
    final pages = _pages.keys.toList()..sort();
    for (final page in pages) {
      final mapped = _pages[page]!;
      if (mapped.chapterPosition != chapterPosition) continue;
      if (mapped.scalarOffsets.any((offset) => offset >= scalarOffset)) {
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
    final pages = _pages.keys.toList()..sort();
    for (final page in pages) {
      final mapped = _pages[page]!;
      if (mapped.chapterPosition != chapterPosition) continue;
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

  static (List<int>, List<int>)? _locate(
    String page,
    _Folded narration,
    int cursor,
  ) {
    final candidates = _candidates(page);
    for (var attempt = 0; attempt < candidates.length; attempt++) {
      final shown = _fold(candidates[attempt]);
      // A trimmed leftover such as a lone page number would match anywhere.
      if (shown.text.length < (attempt == 0 ? 1 : 8)) continue;
      final at = narration.text.indexOf(shown.text, cursor);
      if (at < 0) continue;
      return (
        shown.displayOffsets,
        [for (var i = 0; i < shown.text.length; i++) at + i],
      );
    }
    return null;
  }

  /// The two text extractors may disagree on a few lines of a page. The lines that do match, in
  /// reading order and close together, still place the page when they are most of it.
  static (List<int>, List<int>)? _locateByLines(
    String page,
    _Folded narration,
    int cursor,
  ) {
    final display = <int>[], units = <int>[];
    final unmatched = <(String, List<int>, int)>[];
    final size = narration.text.length;
    final pageLength = _fold(page).text.length;
    var end = cursor, lineStart = 0, total = 0, reach = size;
    for (final line in page.split('\n')) {
      final start = lineStart;
      lineStart += line.length + 1;
      final shown = _fold(line);
      final length = shown.text.length;
      total += length;
      // A short line is only trusted where the previous one ended.
      final limit = length >= 8
          ? math.min(reach, size)
          : math.min(end + length, size);
      if (length == 0 ||
          (units.isEmpty && length < 8) ||
          limit - end < length) {
        continue;
      }
      final at = narration.text.indexOf(shown.text, end);
      if (at < 0 || at + length > limit) {
        unmatched.add((
          shown.text,
          shown.displayOffsets.map((offset) => start + offset).toList(),
          end,
        ));
        continue;
      }
      if (units.isEmpty) reach = at + pageLength * 2;
      display.addAll(shown.displayOffsets.map((offset) => start + offset));
      units.addAll([for (var i = 0; i < length; i++) at + i]);
      end = at + length;
    }
    for (final line in unmatched) {
      _placeSplit(line.$1, line.$2, line.$3, narration, display, units);
    }
    if (units.isEmpty || units.length * 10 < total * 7) return null;
    return (display, units);
  }

  /// A text extractor may return both ends of a paragraph as one line and its middle as the
  /// following ones. Such a line is placed only when its two parts enclose lines already matched.
  static void _placeSplit(
    String line,
    List<int> offsets,
    int gap,
    _Folded narration,
    List<int> display,
    List<int> units,
  ) {
    var index = units.indexWhere((unit) => unit >= gap);
    if (index < 0) return;
    final first = index;
    final head = units[index] - gap, tail = line.length - head;
    final text = narration.text;
    if (head < 4 ||
        tail < 4 ||
        gap + head > text.length ||
        text.substring(gap, gap + head) != line.substring(0, head)) {
      return;
    }
    while (index + 1 < units.length && units[index + 1] == units[index] + 1) {
      index++;
    }
    final resume = units[index] + 1;
    final bound = index + 1 < units.length ? units[index + 1] : text.length;
    if (resume + tail > math.min(text.length, bound) ||
        text.substring(resume, resume + tail) != line.substring(head)) {
      return;
    }
    units.insertAll(index + 1, [for (var i = 0; i < tail; i++) resume + i]);
    display.insertAll(index + 1, offsets.sublist(head));
    units.insertAll(first, [for (var i = 0; i < head; i++) gap + i]);
    display.insertAll(first, offsets.sublist(0, head));
  }

  /// The page as shown, then without layout slugs and a repeated first or last line.
  static List<String> _candidates(String page) {
    final lines = page.split('\n');
    final filled = [
      for (var i = 0; i < lines.length; i++)
        if (lines[i].trim().isNotEmpty) i,
    ];
    bool slug(int i) {
      final lower = lines[i].toLowerCase();
      return lower.contains('.indd') || lower.contains('.qxd');
    }

    final slugs = {
      for (final i in filled)
        if (slug(i)) i,
    };
    final content = filled.where((i) => !slugs.contains(i)).toList();
    if (content.isEmpty) return [page];
    final first = content.first, last = content.last;
    return [
      page,
      for (final edges in [
        <int>[],
        [last],
        [first],
        [first, last],
      ])
        [
          for (var i = 0; i < lines.length; i++)
            slugs.contains(i) || edges.contains(i)
                ? ' ' * lines[i].length
                : lines[i],
        ].join('\n'),
    ];
  }

  static const _accents = {
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'ç': 'c',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ñ': 'n',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ý': 'y',
    'ÿ': 'y',
  };
  static final _keep = RegExp(r'[\p{L}\p{N}]', unicode: true);

  static _Folded _fold(String text) {
    final out = StringBuffer();
    final display = <int>[], scalars = <int>[];
    var offset = 0, scalar = 0;
    for (final rune in text.runes) {
      final shown = String.fromCharCode(rune);
      final lower = shown.toLowerCase();
      final folded = _accents[lower] ?? lower;
      for (final unit in folded.runes) {
        final piece = String.fromCharCode(unit);
        if (!_keep.hasMatch(piece)) continue;
        out.write(piece);
        for (var i = 0; i < piece.length; i++) {
          display.add(offset);
          scalars.add(scalar);
        }
      }
      offset += shown.length;
      scalar++;
    }
    return _Folded(out.toString(), display, scalars);
  }
}

/// Reads the text of every page of the PDF at [path] and places it on the narration of [chapters].
Future<PdfReadingAudioMap?> loadPdfReadingAudioMap(
  String path,
  List<FulltextChapter> chapters,
) async {
  final document = await PdfDocument.openFile(path);
  try {
    final texts = <String>[];
    for (final page in document.pages) {
      texts.add((await page.loadText())?.fullText ?? '');
    }
    return PdfReadingAudioMap(chapters, texts);
  } finally {
    await document.dispose();
  }
}

/// Where this book's audio is, as source positions the PDF reader can place on a page.
Stream<ReaderListeningPosition> pdfNarrationPositions(
  AudioPlayerInterface player,
  String bookId,
  List<FulltextChapter> chapters,
) => player.position
    .map((_) {
      final playerIndex = player.currentIndexValue;
      if (playerIndex == null || player.currentBookId != bookId) return null;
      final queue = player.chapterIndexForPlayerIndex(playerIndex);
      if (queue < 0 || queue >= player.chapters.length) return null;
      final source = player.chapters[queue].index;
      if (source < 0 || source >= chapters.length) return null;
      return estimatedSentenceStart(
        chapter: chapters[source],
        position: source,
        seconds: player.positionSeconds,
        durationSeconds: player.durationSeconds,
      );
    })
    .where((position) => position != null)
    .cast<ReaderListeningPosition>();

/// Like [pdfNarrationPositions], but reads the parsed book on demand: a PDF opened
/// before its text is parsed starts following as soon as the book is there.
Stream<ReaderListeningPosition> pdfFollowPositions(
  AudioPlayerInterface player,
  String bookId,
  Future<EbookFulltext?> Function() readBook,
) async* {
  List<FulltextChapter>? chapters;
  await for (final _ in player.position) {
    chapters ??= (await readBook())?.chapters;
    if (chapters == null) continue;
    final position = _narrationPosition(player, bookId, chapters);
    if (position != null) yield position;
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
  return estimatedSentenceStart(
    chapter: chapters[source],
    position: source,
    seconds: player.positionSeconds,
    durationSeconds: player.durationSeconds,
  );
}
