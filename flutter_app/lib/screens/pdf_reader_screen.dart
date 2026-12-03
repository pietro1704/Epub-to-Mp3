import '../models/reader_listening_position.dart';
import '../services/reader/narration_pairing.dart';
import '../services/reader/pdf_reading_audio_map.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../models/app_settings.dart';
import '../services/latency_observation.dart';
import '../services/conversion/pdf_ocr_preparer.dart';
import '../services/reader/pdf_highlight_geometry.dart';
import '../views/reader_toc_rows.dart';
import 'pdf_paged_layout.dart';

typedef PdfViewerBuilder = Widget Function(
  BuildContext context,
  String path,
  int initialPage,
  ValueChanged<int> onPageChanged,
);
typedef PdfNarrationLoader = Future<PdfReadingAudioMap?> Function();

/// Audio of this book that is paused somewhere: where, and its elapsed time as text.
typedef PdfPausedAudio = ({ReaderListeningPosition position, String time});

/// A touch on page text: the zero based page, its text and the UTF-16 offset touched.
typedef PdfTextTouch = ({int page, String text, int character, bool longPress});

typedef PdfDocumentLoader = Future<void> Function();
typedef PdfContentsLoader = Future<List<PdfContentsRow>> Function();

/// Reads the text of every page of a PDF file.
final pdfPageTextsProvider = Provider<Future<List<String>> Function(String)>(
  (_) => readPdfPageTexts,
);

bool isPdfFilePath(String path) => path.toLowerCase().endsWith('.pdf');

class PdfPageStore {
  PdfPageStore(this._prefs);

  final SharedPreferences _prefs;
  static const _prefix = 'reader.pdf.page.';

  int loadPage(String bookId) => _prefs.getInt('$_prefix$bookId') ?? 1;

  /// The page the reader last showed; null for a PDF that was never opened.
  int? savedPage(String bookId) => _prefs.getInt('$_prefix$bookId');

  Future<void> savePage(String bookId, int page) async {
    await _prefs.setInt('$_prefix$bookId', page.clamp(1, 1 << 30));
  }
}

const _accentFrom = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿ';
const _accentTo = 'aaaaaaceeeeiiiinooooouuuuyy';

/// Lowercases and strips Latin accents one char for one char, so offsets stay valid.
String foldForSearch(String text) {
  final out = StringBuffer();
  for (final c in text.toLowerCase().split('')) {
    final i = _accentFrom.indexOf(c);
    out.write(i < 0 ? c : _accentTo[i]);
  }
  return out.toString();
}

/// Start offsets of every case- and accent-insensitive match of [query] in [text].
List<int> pdfSearchOffsets(String text, String query) {
  final hay = foldForSearch(text);
  final needle = foldForSearch(query);
  if (needle.isEmpty) return const [];
  return [
    for (
      var at = hay.indexOf(needle);
      at >= 0;
      at = hay.indexOf(needle, at + needle.length)
    )
      at,
  ];
}

/// OCR character rectangles of one-based [page] from the sidecar next to [pdfPath], or empty.
List<PdfRect> pdfOcrCharacterRects(
  String pdfPath,
  int page,
  double pageWidth,
  double pageHeight,
) {
  try {
    final map = jsonDecode(File('$pdfPath.ocr.json').readAsStringSync()) as Map;
    final text = (map['pages'] as Map)['$page'] as String?;
    final raw = (map['words'] as Map?)?['$page'] as List?;
    if (text == null || raw == null) return const [];
    final words = [
      for (final w in raw.cast<Map>())
        OcrWordBox(
          (w['start'] as num).toInt(),
          (w['length'] as num).toInt(),
          (w['x'] as num).toDouble(),
          (w['y'] as num).toDouble(),
          (w['width'] as num).toDouble(),
          (w['height'] as num).toDouble(),
        ),
    ];
    return ocrCharacterRects(words, text.length, pageWidth, pageHeight);
  } on Object {
    return const [];
  }
}

/// Matches (zero based page, character range) of [query] in the OCR text kept in the sidecar next
/// to the PDF. A scanned page has no text layer, so its words are only there; the range lets the
/// word boxes of the sidecar highlight the match.
List<PdfHighlight> pdfOcrSearchHits(String pdfPath, String query) {
  final needle = foldForSearch(query);
  if (needle.isEmpty) return const [];
  try {
    final map = jsonDecode(File('$pdfPath.ocr.json').readAsStringSync()) as Map;
    final hits = <PdfHighlight>[];
    for (final entry in (map['pages'] as Map).entries) {
      final page = int.parse('${entry.key}') - 1;
      final text = foldForSearch('${entry.value}');
      var at = text.indexOf(needle);
      while (at >= 0) {
        hits.add(PdfHighlight(page, at, at + needle.length));
        at = text.indexOf(needle, at + needle.length);
      }
    }
    return hits;
  } on Object {
    return const [];
  }
}

/// Index of the character at or just beside ([x], [y]) in PDF page coordinates, or null.
int? pdfCharacterAt(List<PdfRect> characters, double x, double y) {
  // pdfium boxes hug the glyphs, so a finger gets some slack, in PDF points.
  const reach = 6.0;
  int? nearest;
  var distance = reach * reach;
  for (var i = 0; i < characters.length; i++) {
    final c = characters[i];
    if (c.isEmpty) continue;
    final dx = max(0.0, max(c.left - x, x - c.right));
    final dy = max(0.0, max(c.bottom - y, y - c.top));
    final away = dx * dx + dy * dy;
    if (away == 0) return i;
    if (away <= distance) {
      nearest = i;
      distance = away;
    }
  }
  return nearest;
}

/// Where the word around the UTF-16 offset [character] of [text] starts.
int pdfWordStart(String text, int character) {
  final space = RegExp(r'\s');
  var start = character.clamp(0, text.length);
  while (start > 0 && !space.hasMatch(text[start - 1])) {
    start--;
  }
  return start;
}

/// Text layer of [page], waiting for it: the viewer loads pages progressively and
/// loadText() is null until then. Null when the document closes first.
Future<PdfPageRawText?> pdfPageRawText(PdfPage page) async =>
    (await page.waitForLoaded())?.loadText();

/// OCR text of one-based [page] from the sidecar next to [pdfPath], or empty.
String pdfOcrPageText(String pdfPath, int page) {
  try {
    final map = jsonDecode(File('$pdfPath.ocr.json').readAsStringSync()) as Map;
    return (map['pages'] as Map)['$page'] as String? ?? '';
  } on Object {
    return '';
  }
}

/// What each page says for the narration map.
/// Like Apple, a page without a text layer says its stored OCR text.
List<String> withOcrPageTexts(String pdfPath, List<String> textLayers) => [
  for (final (index, text) in textLayers.indexed)
    text.trim().isEmpty ? pdfOcrPageText(pdfPath, index + 1) : text,
];

class PdfReaderScreen extends StatefulWidget {
  const PdfReaderScreen({
    this.textTouches,
    super.key,
    required this.bookId,
    required this.title,
    required this.filePath,
    required this.prefs,
    this.layout = ReaderLayout.scrolling,
    this.viewerBuilder,
    this.loadDocument,
    this.repairOcrWordBoxes,
    this.loadContents,
    this.loadNarration,
    this.onListenFrom,
    this.onListeningPosition,
    this.followNarration,
    this.narrationPairRequest,
    this.onPairedChanged,
    this.onChromeVisibility,
    this.pausedAudio,
    this.resumeAudio,
    this.playingAudio,
    this.pauseAudio,
    this.highlight,
    this.searchText,
    this.goToPage,
    this.onBack,
    this.pageCount,
  });

  /// Page total override for tests; the real count comes from the open document.
  final int? pageCount;

  /// Leaves the reader; a restored PDF is the root route, so it owns Back and Escape.
  final VoidCallback? onBack;

  final String bookId;
  final String title;
  final String filePath;
  final SharedPreferences prefs;

  /// The reader layout setting of this book.
  final ReaderLayout layout;
  final PdfViewerBuilder? viewerBuilder;
  final PdfDocumentLoader? loadDocument;

  /// Restores word coordinates for older scans without replacing their OCR text.
  final Future<int> Function(String path)? repairOcrWordBoxes;

  /// The automatic contents list; the Contents action shows only when it has rows.
  final PdfContentsLoader? loadContents;

  /// The page-to-narration map; Listen shows only once the book has been parsed for listening.
  final PdfNarrationLoader? loadNarration;
  final Future<void> Function(ReaderListeningPosition position)? onListenFrom;

  /// Tells the host the position of the page on screen, so Play on a new job starts there.
  final ValueChanged<ReaderListeningPosition?>? onListeningPosition;

  /// Where the narration is; the reader turns to its page when the narrated page changes.
  final Stream<ReaderListeningPosition>? followNarration;

  /// Reads the latest request with each position, even if the seek reports before a rebuild.
  final int Function()? narrationPairRequest;

  /// Whether the page shows the narration; false while following is paused.
  final ValueChanged<bool>? onPairedChanged;
  final ValueChanged<bool>? onChromeVisibility;

  /// The book's paused audio, if any; with [resumeAudio] it drives the play choice.
  final Future<PdfPausedAudio?> Function()? pausedAudio;
  final Future<void> Function()? resumeAudio;

  /// The book's audio while it is playing, and the way to pause it: Play on the page
  /// being narrated pauses instead of restarting.
  final Future<PdfPausedAudio?> Function()? playingAudio;
  final Future<void> Function()? pauseAudio;

  /// Receives the narration highlight as page text offsets (zero-based page, end exclusive).
  final ValueNotifier<PdfHighlight?>? highlight;

  /// Finds [query] in the document, in reading order; defaults to the page text of the open PDF.
  final Future<List<PdfHighlight>> Function(String query)? searchText;

  /// Turns to a one-based page; defaults to the viewer controller.
  final Future<void> Function(int page)? goToPage;

  /// Touches from outside the native viewer (tests, which replace it).
  final Stream<PdfTextTouch>? textTouches;

  @override
  State<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

/// PDF-LANDSCAPE-LAYOUT: in landscape the whole-page fit leaves a tiny page in a gray strip,
/// so the page fills the width instead; portrait keeps the whole-page fit.
double initialPdfZoom({
  required bool landscape,
  required double fitZoom,
  required double coverZoom,
}) => landscape ? coverZoom : fitZoom;

/// The parameters the screen gives its native viewer, readable without opening one.
abstract interface class PdfViewerParamsSource {
  PdfViewerParams get viewerParams;
}

/// A highlight on the zero-based [page] at page text characters [start]..[end).
class PdfHighlight {
  const PdfHighlight(this.page, this.start, this.end, {this.measured = false});
  final int page;
  final int start;
  final int end;
  final bool measured;
}

class _PdfReaderScreenState extends State<PdfReaderScreen>
    implements PdfViewerParamsSource {
  late final PdfPageStore _pages = PdfPageStore(widget.prefs);
  late final PdfViewerController _controller = PdfViewerController();
  late int _page = _pages.loadPage(widget.bookId);
  Object? _error;
  bool _loading = false;
  bool _chromeVisible = true;
  String? _readerJourneyId;
  List<PdfContentsRow> _contents = const [];
  PdfReadingAudioMap? _narration;
  StreamSubscription<ReaderListeningPosition>? _followSub;
  int? _narratedPage;
  int? _lastNarrationPairRequest;

  /// The listening the reader asked for and its audio has not reached yet: the page it starts on
  /// and the page shown when it was asked.
  ({int narrated, int shown})? _askedListening;

  @override
  void initState() {
    super.initState();
    _readerJourneyId = latencyObservations.begin(
      LatencyJourneyKind.readerOpen,
      LatencyTransition.interactionRequested,
      documentKind: LatencyDocumentKind.selectableTextPdf,
    );
    if (widget.loadDocument == null && !File(widget.filePath).existsSync()) {
      _error = StateError('cannot open PDF: ${widget.filePath}');
      _cancelReaderJourney();
    } else {
      _loading = true;
      unawaited(_load());
      unawaited(_refreshOcrWordBoxes());
    }
    unawaited(_loadContents());
    unawaited(_loadNarration());
    _lastNarrationPairRequest = widget.narrationPairRequest?.call();
    _followSub = widget.followNarration?.listen(_narrationMoved);
    _touchSub = widget.textTouches?.listen(_touched);
  }

  @override
  void dispose() {
    unawaited(_touchSub?.cancel());
    _followSub?.cancel();
    _searchField.dispose();
    super.dispose();
  }

  void _narrationMoved(ReaderListeningPosition position) {
    if (!mounted) return;
    // The book may have been parsed after this PDF opened; narrating proves it exists now.
    if (_narration == null && !_loadingNarration) unawaited(_loadNarration());
    final map = _narration;
    if (map == null) return;
    // A listening position names its chapter by place in the list; the parser's own numbers differ.
    final at = position.chapterIndex;
    if (at < 0 || at >= map.chapters.length) return;
    final page = map.pageAt(
      chapterPosition: at,
      scalarOffset: position.textOffset,
    );
    final word = position is PdfNarrationPosition
        ? map.displayWord(position)
        : null;
    final highlight = word != null
        ? PdfHighlight(word.page, word.start, word.end, measured: true)
        : _sentence(map, at, position.textOffset);
    final previous = _shown;
    _shown = highlight;
    widget.highlight?.value = highlight;
    if (_controller.isReady &&
        (highlight?.page == _page - 1 || previous?.page == _page - 1)) {
      _controller.invalidate();
    }
    if (page == null) return;
    final asked = _askedListening;
    if (asked != null && page == asked.narrated) {
      // The listening the reader asked for has arrived: it is followed, whatever page was
      // turned before it. A page turned since the request still stays.
      _askedListening = null;
      if (_page == asked.shown) {
        _pairing.resume();
        _narratedPage = null;
      }
    }
    // Off the page that was narrated: the reader turned it, and stays there.
    if (_narratedPage != null && _page - 1 != _narratedPage) {
      _pairing.suspendAfterManualTurn();
    }
    final rePair = _takePairRequest();
    if (rePair) _pairing.resume();
    final moved = page != _narratedPage;
    _narratedPage = page;
    final target = _pairing.targetPage(
      shown: _page - 1,
      narrated: page,
      follow: moved || rePair,
    );
    if (target != null) _showNarratedPage(target);
    _publishPairing();
  }

  final _pairing = NarrationPairing();
  bool? _publishedPairing;

  bool _takePairRequest() {
    final request = widget.narrationPairRequest?.call();
    if (request == null || request == _lastNarrationPairRequest) return false;
    _lastNarrationPairRequest = request;
    return true;
  }

  void _showNarratedPage(int page) {
    _pageChanged(page + 1);
    unawaited(_goToPage(page + 1));
  }

  void _publishPairing() {
    final narrated = _narratedPage;
    if (narrated == null) return;
    final paired = narrated == _page - 1;
    if (paired == _publishedPairing) return;
    _publishedPairing = paired;
    // A page change can arrive while the viewer is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onPairedChanged?.call(paired);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  PdfHighlight? _shown;
  PdfHighlight? _found;
  bool _searching = false;
  List<PdfHighlight> _hits = const [];
  int _hitIndex = 0;
  final _searchField = TextEditingController();

  Future<List<PdfHighlight>> _searchDocument(String query) async {
    final custom = widget.searchText;
    if (custom != null) return custom(query);
    final hits = <PdfHighlight>[];
    if (_controller.isReady) {
      for (final page in _controller.document.pages) {
        final text = (await pdfPageRawText(page))?.fullText;
        if (text == null) continue;
        for (final at in pdfSearchOffsets(text, query)) {
          hits.add(PdfHighlight(page.pageNumber - 1, at, at + query.length));
        }
      }
    }
    final seen = {for (final hit in hits) hit.page};
    hits.addAll(
      pdfOcrSearchHits(
        widget.filePath,
        query,
      ).where((hit) => !seen.contains(hit.page)),
    );
    hits.sort((a, b) => a.page != b.page ? a.page - b.page : a.start - b.start);
    return hits;
  }

  Future<void> _runSearch(String query) async {
    final text = query.trim();
    if (text.isEmpty) return;
    final hits = await _searchDocument(text);
    if (!mounted) return;
    setState(() {
      _hits = hits;
      _hitIndex = 0;
    });
    await _showHit();
  }

  Future<void> _stepHit(int delta) async {
    if (_hits.isEmpty) return;
    setState(() => _hitIndex = (_hitIndex + delta) % _hits.length);
    await _showHit();
  }

  Future<void> _showHit() async {
    _found = _hits.isEmpty ? null : _hits[_hitIndex];
    final hit = _found;
    if (hit != null) {
      _pageChanged(hit.page + 1);
      await _goToPage(hit.page + 1);
    }
    if (widget.viewerBuilder == null) _controller.invalidate();
  }

  void _closeSearch() {
    _found = null;
    setState(() {
      _searching = false;
      _hits = const [];
    });
    if (widget.viewerBuilder == null) _controller.invalidate();
  }

  Widget _searchBar() => Card(
    child: Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              key: const ValueKey('pdf-search-field'),
              controller: _searchField,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: _runSearch,
              decoration: const InputDecoration(border: InputBorder.none),
            ),
          ),
        ),
        if (_hits.isNotEmpty) Text('${_hitIndex + 1} / ${_hits.length}'),
        IconButton(
          key: const ValueKey('pdf-search-previous'),
          tooltip: 'Previous match',
          onPressed: _hits.isEmpty ? null : () => _stepHit(_hits.length - 1),
          icon: const Icon(Icons.keyboard_arrow_up),
        ),
        IconButton(
          key: const ValueKey('pdf-search-next'),
          tooltip: 'Next match',
          onPressed: _hits.isEmpty ? null : () => _stepHit(1),
          icon: const Icon(Icons.keyboard_arrow_down),
        ),
        IconButton(
          tooltip: 'Close search',
          onPressed: _closeSearch,
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );
  final Map<int, List<PdfRect>> _characters = {};
  final Map<int, String> _texts = {};
  StreamSubscription<PdfTextTouch>? _touchSub;

  Future<void> _refreshOcrWordBoxes() async {
    final repaired = await widget.repairOcrWordBoxes?.call(widget.filePath);
    if (!mounted || repaired == null || repaired == 0) return;
    // A search or narration may already have requested boxes during repair.
    _characters.removeWhere((_, rectangles) => rectangles.isEmpty);
    if (_controller.isReady) _controller.invalidate();
  }

  /// A tap or long press on the native viewer; true when it landed on text and was used.
  bool _viewerTapped(
    BuildContext context,
    PdfViewerController controller,
    PdfViewerGeneralTapHandlerDetails details,
  ) {
    final longPress = details.type == PdfViewerGeneralTapType.longPress;
    if (!longPress && details.type != PdfViewerGeneralTapType.tap) return false;
    final hit = controller.getPdfPageHitTestResult(
      details.documentPosition,
      useDocumentLayoutCoordinates: true,
    );
    if (hit == null) return false;
    final number = hit.page.pageNumber;
    final character = pdfCharacterAt(
      _characters[number] ?? const [],
      hit.offset.x,
      hit.offset.y,
    );
    final text = _texts[number];
    if (character == null || text == null) return false;
    return _touched((
      page: number - 1,
      text: text,
      character: character,
      longPress: longPress,
    ));
  }

  /// Offers "Play from here" at the start of the touched word. A tap on text the narration does
  /// not carry keeps its usual meaning; a long press says why it cannot play.
  bool _touched(PdfTextTouch touch) {
    final map = _narration;
    if (map == null || widget.onListenFrom == null) return false;
    final anchor = map.anchor(
      touch.page,
      character: pdfWordStart(touch.text, touch.character),
    );
    if (anchor == null && !touch.longPress) return false;
    unawaited(_offerPlayFrom(anchor));
    return true;
  }

  Future<void> _offerPlayFrom(PdfNarrationAnchor? anchor) async {
    final t = AppLocalizations.of(context)!;
    final play = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('pdf-play-from-here'),
              leading: const Icon(Icons.play_arrow),
              title: Text(t.readerPlayFromHere),
              subtitle: anchor == null ? Text(t.pdfAudioUnavailable) : null,
              enabled: anchor != null,
              onTap: () => Navigator.pop(sheet, true),
            ),
            ListTile(
              leading: const Icon(Icons.close),
              title: Text(t.cancel),
              onTap: () => Navigator.pop(sheet, false),
            ),
          ],
        ),
      ),
    );
    if (play != true || anchor == null || !mounted) return;
    await _listenAt(
      ReaderListeningPosition(anchor.chapterPosition, anchor.scalarOffset),
    );
  }

  bool _skippedAnnounced = false;

  /// Starts listening and, once per reader, says how many pages the narration leaves out.
  Future<void> _listenAt(ReaderListeningPosition position) async {
    final skipped = _narration?.skippedPages ?? 0;
    final starts = _narration?.pageAt(
      chapterPosition: position.chapterIndex,
      scalarOffset: position.textOffset,
    );
    _askedListening = starts == null ? null : (narrated: starts, shown: _page);
    await widget.onListenFrom?.call(position);
    if (!mounted || _skippedAnnounced || skipped == 0) return;
    _skippedAnnounced = true;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        content: Text(AppLocalizations.of(context)!.pdfPagesSkipped(skipped)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(MaterialLocalizations.of(dialog).okButtonLabel),
          ),
        ],
      ),
    );
  }

  void _paintHighlight(Canvas canvas, Rect pageRect, PdfPage page) {
    // Boxes of every page on screen, so a touch can be placed on its text.
    if (!_characters.containsKey(page.pageNumber)) {
      unawaited(_loadCharacters(page));
    }
    final color = _shown?.measured == true
        ? const Color(0xAAFFC107)
        : const Color(0x66FFC107);
    _paintRange(canvas, pageRect, page, _shown, color);
    _paintRange(canvas, pageRect, page, _found, const Color(0x6642A5F5));
  }

  void _paintRange(
    Canvas canvas,
    Rect pageRect,
    PdfPage page,
    PdfHighlight? shown,
    Color color,
  ) {
    if (shown == null || page.pageNumber - 1 != shown.page) return;
    final characters = _characters[page.pageNumber];
    if (characters == null) {
      unawaited(_loadCharacters(page));
      return;
    }
    final paint = Paint()..color = color;
    for (final rect in pdfHighlightRects(characters, shown.start, shown.end)) {
      canvas.drawRect(
        rect.toRectInDocument(page: page, pageRect: pageRect),
        paint,
      );
    }
  }

  Future<void> _loadCharacters(PdfPage page) async {
    _characters[page.pageNumber] = const [];
    final text = await pdfPageRawText(page);
    if (!mounted) return;
    var rects = text?.charRects ?? const <PdfRect>[];
    var content = text?.fullText ?? '';
    if (rects.isEmpty) {
      // A scanned page has no text layer: place the narration with the OCR word boxes.
      content = pdfOcrPageText(widget.filePath, page.pageNumber);
      rects = pdfOcrCharacterRects(
        widget.filePath,
        page.pageNumber,
        page.width,
        page.height,
      );
    }
    if (rects.isEmpty) return;
    _characters[page.pageNumber] = rects;
    _texts[page.pageNumber] = content;
    _controller.invalidate();
  }

  /// The sentence holding narration scalar [offset] of chapter [at], as characters of its page.
  PdfHighlight? _sentence(PdfReadingAudioMap map, int at, int offset) {
    final text = map.scalarsOf(at);
    if (offset < 0 || offset >= text.length) return null;
    bool ends(int rune) => rune == 0x2E || rune == 0x21 || rune == 0x3F;
    var start = offset;
    while (start > 0 && !ends(text[start - 1])) {
      start--;
    }
    var end = offset;
    while (end < text.length && !ends(text[end])) {
      end++;
    }
    if (end < text.length) end++;
    while (start < end && text[start] <= 0x20) {
      start++;
    }
    // The mapped glyphs are letters and digits: the closing mark follows the last one on the page.
    final closed = end <= text.length && end > start && ends(text[end - 1]);
    final shown = map.displayRange(chapterPosition: at, start: start, end: end);
    return shown == null
        ? null
        : PdfHighlight(shown.page, shown.start, shown.end + (closed ? 1 : 0));
  }

  bool _loadingNarration = false;

  Future<void> _loadNarration() async {
    _loadingNarration = true;
    try {
      final map = await widget.loadNarration?.call();
      if (mounted && map != null) {
        setState(() => _narration = map);
        // Pages drawn before the OCR ran have no boxes yet: look again.
        _characters.removeWhere((_, rectangles) => rectangles.isEmpty);
        if (_controller.isReady) _controller.invalidate();
        _reportPosition();
      }
    } catch (_) {
      // Without a map the page cannot be placed on the narration, so Listen stays hidden.
    } finally {
      _loadingNarration = false;
      if (mounted && !_loading) _retryNarration();
    }
  }

  bool _narrationRetried = false;

  void _retryNarration() {
    if (_narration != null || _loadingNarration || _narrationRetried) return;
    _narrationRetried = true;
    unawaited(_loadNarration());
  }

  Future<void> _listenFromPage() async {
    final map = _narration;
    final here = map?.playbackAnchor(_page - 1);
    if (map == null) return;
    if (here == null) {
      final t = AppLocalizations.of(context)!;
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(t.readerPlayFromHere),
          content: Text(t.pdfAudioUnavailable),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(MaterialLocalizations.of(dialog).okButtonLabel),
            ),
          ],
        ),
      );
      return;
    }
    final playingNow = await widget.playingAudio?.call();
    final paused = playingNow ?? await widget.pausedAudio?.call();
    final isPlaying = playingNow != null;
    if (!mounted) return;
    if (paused != null) {
      final at = paused.position.chapterIndex;
      final audioPage = at < 0 || at >= map.chapters.length
          ? null
          : map.pageAt(
              chapterPosition: at,
              scalarOffset: paused.position.textOffset,
            );
      if (audioPage != null) {
        // Audio on the page shown: play acts directly; elsewhere the person chooses.
        if (audioPage + 1 == _page) {
          await (isPlaying ? widget.pauseAudio : widget.resumeAudio)?.call();
          return;
        }
        final back = await _askWhere(audioPage + 1, paused.time);
        if (!mounted || back == null) return;
        if (back) {
          if (!isPlaying) await widget.resumeAudio?.call();
          return;
        }
      }
    }
    await _listenAt(
      ReaderListeningPosition(here.chapterPosition, here.scalarOffset),
    );
  }

  Future<bool?> _askWhere(int audioPage, String time) {
    final t = AppLocalizations.of(context)!;
    return showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(t.resumeChoiceTitle),
        content: Text(t.pdfResumeChoiceMessage('$_page', '$audioPage', time)),
        actions: [
          TextButton(
            key: const ValueKey('resume-choice-here'),
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t.playerDivergenceListenPage(_page)),
          ),
          TextButton(
            key: const ValueKey('resume-choice-audio'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t.pdfResumeChoiceBackToAudio('$audioPage', time)),
          ),
        ],
      ),
    );
  }

  Future<void> _loadContents() async {
    try {
      final rows = await widget.loadContents?.call() ?? const [];
      if (mounted && rows.isNotEmpty) setState(() => _contents = rows);
    } catch (_) {
      // No contents list is the same as a book without one.
    }
  }

  Future<void> _showContents() async {
    final page = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final row in _contents)
              ListTile(
                key: ValueKey('pdf-contents-${row.page}'),
                contentPadding: EdgeInsets.only(left: 16.0 + 16 * row.level),
                title: Text(row.title),
                trailing: Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Text('${row.page}'),
                ),
                onTap: () => Navigator.pop(context, row.page),
              ),
          ],
        ),
      ),
    );
    if (page != null) await _goToPage(page);
  }

  Future<void> _load() async {
    try {
      if (widget.loadDocument != null) {
        await widget.loadDocument!();
      } else if (!await File(widget.filePath).exists()) {
        throw StateError('cannot open PDF: ${widget.filePath}');
      }
      if (!mounted) return;
      setState(() => _loading = false);
      _completeReaderJourney();
      // The first narration load can lose to the document opening (reopened from the player);
      // retry once the document is ready so Listen does not stay hidden.
      _retryNarration();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
      _cancelReaderJourney();
    }
  }

  void _completeReaderJourney() {
    final id = _readerJourneyId;
    if (id == null) return;
    latencyObservations.record(id, LatencyTransition.firstPdfPage);
    latencyObservations.finish(id);
    _readerJourneyId = null;
  }

  void _cancelReaderJourney() {
    final id = _readerJourneyId;
    if (id == null) return;
    latencyObservations.cancel(id);
    _readerJourneyId = null;
  }

  void _pageChanged(int page) {
    if (page < 1) return;
    setState(() => _page = page);
    unawaited(_pages.savePage(widget.bookId, page));
    _reportPosition();
    _publishPairing();
  }

  void _reportPosition() {
    final map = _narration;
    final here = map?.playbackAnchor(_page - 1);
    if (map == null || here == null) return;
    widget.onListeningPosition?.call(
      ReaderListeningPosition(here.chapterPosition, here.scalarOffset),
    );
  }

  void _setChrome(bool visible) {
    setState(() => _chromeVisible = visible);
    widget.onChromeVisibility?.call(visible);
  }

  Widget _viewer() {
    final builder = widget.viewerBuilder;
    if (builder != null) {
      return builder(context, widget.filePath, _page, _pageChanged);
    }
    return PdfViewer.file(
      widget.filePath,
      controller: _controller,
      initialPageNumber: _page,
      params: viewerParams,
    );
  }

  /// One page at a time. A phone in landscape scrolls at page width instead, as the
  /// iPhone does; desktop windows are landscape and page, as the Mac does.
  bool get _paged {
    if (widget.layout != ReaderLayout.paginated) return false;
    final phone =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    return !phone || MediaQuery.orientationOf(context) == Orientation.portrait;
  }

  /// A fling turns the page unless the page is zoomed wider than the view.
  void _swiped(ScaleEndDetails details) {
    final step = pdfSwipeStep(details.velocity.pixelsPerSecond);
    if (step == 0) return;
    if (widget.viewerBuilder == null && _controller.isReady) {
      final page = _controller.layout.pageLayouts[_page - 1];
      final visible = _controller.visibleRect;
      final atEdge = step > 0
          ? visible.right >= page.right - 1
          : visible.left <= page.left + 1;
      if (!atEdge) return;
    }
    _turn(step);
  }

  void _turn(int step) {
    final page = _page + step;
    if (page < 1 || page > (_total ?? 1 << 30)) return;
    _pageChanged(page);
    unawaited(_goToPage(page));
  }

  @override
  void didUpdateWidget(PdfReaderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Asked back while the audio is paused: no position will arrive to do it.
    final narrated = _narratedPage;
    if (narrated != null && _takePairRequest()) {
      _pairing.resume();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (narrated != _page - 1) _showNarratedPage(narrated);
      });
    }
    if (oldWidget.layout == widget.layout) return;
    // The new layout moves every page; return to the one being read.
    final page = _page;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_goToPage(page));
    });
  }

  @override
  PdfViewerParams get viewerParams {
    final paged = _paged;
    return PdfViewerParams(
      layoutPages: paged ? pdfPagedLayout : null,
      normalizeMatrix: paged
          ? (matrix, view, layout, controller) =>
                pdfClampToPage(matrix, view, layout)
          : null,
      onInteractionEnd: paged ? _swiped : null,
      onKey: paged
          ? (params, key, isRealKeyPress) {
              if (key == LogicalKeyboardKey.arrowLeft ||
                  key == LogicalKeyboardKey.arrowUp) {
                _turn(-1);
                return true;
              }
              if (key == LogicalKeyboardKey.arrowRight ||
                  key == LogicalKeyboardKey.arrowDown) {
                _turn(1);
                return true;
              }
              return null;
            }
          : null,
      // ignore: deprecated_member_use
      calculateInitialZoom: (document, controller, fitZoom, coverZoom) =>
          initialPdfZoom(
            // A paged view shows the whole page.
            landscape:
                !paged &&
                MediaQuery.orientationOf(context) == Orientation.landscape,
            fitZoom: fitZoom,
            coverZoom: coverZoom,
          ),
      onPageChanged: (page) {
        if (page != null) _pageChanged(page);
      },
      pagePaintCallbacks: [_paintHighlight],
      onGeneralTap: _viewerTapped,
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        if (widget.onBack != null)
          const SingleActivator(LogicalKeyboardKey.escape): widget.onBack!,
      },
      child: Focus(autofocus: true, child: _scaffold(context)),
    );
  }

  Widget _scaffold(BuildContext context) {
    return Scaffold(
      appBar: _chromeVisible
          ? AppBar(
              leading: widget.onBack == null
                  ? null
                  : BackButton(onPressed: widget.onBack),
              title: Text(widget.title),
              actions: [
                IconButton(
                  key: const ValueKey('pdf-search-button'),
                  tooltip: 'Search',
                  onPressed: () => setState(() => _searching = true),
                  icon: const Icon(Icons.search),
                ),
                if (_narration != null && widget.onListenFrom != null)
                  IconButton(
                    key: const ValueKey('pdf-listen-button'),
                    tooltip: 'Listen from this page',
                    onPressed: _listenFromPage,
                    icon: const Icon(Icons.headphones),
                  ),
                if (_contents.isNotEmpty)
                  IconButton(
                    key: const ValueKey('pdf-contents-button'),
                    tooltip: AppLocalizations.of(context)!.tableOfContents,
                    onPressed: _showContents,
                    icon: const Icon(Icons.list),
                  ),
                IconButton(
                  tooltip: 'Hide controls',
                  onPressed: () => _setChrome(false),
                  icon: const Icon(Icons.fullscreen),
                ),
              ],
            )
          : null,
      body: Stack(
        children: [
          Positioned.fill(
            child: _loading
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(
                          key: Key('pdf-reader-loading'),
                        ),
                        ValueListenableBuilder<({int page, int total})?>(
                          valueListenable: pdfOcrProgress,
                          builder: (context, ocr, _) {
                            final t = AppLocalizations.of(context);
                            if (ocr == null || t == null) {
                              return const SizedBox.shrink();
                            }
                            return Padding(
                              padding: const EdgeInsets.only(top: 16),
                              child: Text(
                                t.ocrRecognizingPage(ocr.page, ocr.total),
                                key: const ValueKey('ocr-progress'),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  )
                : _error != null
                ? _errorView()
                : _viewer(),
          ),
          if (_chromeVisible && !_loading && _error == null)
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Card(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      tooltip: 'Previous page',
                      onPressed: _page > 1 ? () => _goToPage(_page - 1) : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text('Page $_page'),
                    IconButton(
                      tooltip: 'Next page',
                      onPressed: _page < (_total ?? 1 << 30)
                          ? () => _goToPage(_page + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
            ),
          if (_searching)
            Positioned(left: 12, right: 12, top: 12, child: _searchBar()),
          if (!_chromeVisible)
            Positioned(
              top: 12,
              right: 12,
              child: FloatingActionButton.small(
                tooltip: 'Show controls',
                onPressed: () => _setChrome(true),
                child: const Icon(Icons.fullscreen_exit),
              ),
            ),
        ],
      ),
    );
  }

  int? get _total =>
      widget.pageCount ??
      (_controller.isReady ? _controller.document.pages.length : null);

  Future<void> _goToPage(int page) async {
    if (page < 1 || page > (_total ?? 1 << 30)) return;
    final custom = widget.goToPage;
    if (custom != null) return custom(page);
    if (!_controller.isReady) return;
    await _controller.goToPage(pageNumber: page);
  }

  Widget _errorView() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.error_outline),
        const SizedBox(height: 12),
        Text('PDF error: $_error', textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () {
            setState(() {
              _loading = true;
              _error = null;
            });
            unawaited(_load());
          },
          child: const Text('Retry'),
        ),
      ],
    ),
  );
}
