import '../../models/reader_listening_position.dart';
import 'narration_pairing.dart';
import 'pdf_reading_audio_map.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../../models/app_settings.dart';
import '../../services/latency_observation.dart';
import '../conversion/pdf_ocr_preparer.dart';
import 'pdf_highlight_geometry.dart';
import 'reader_toc_rows.dart';
import 'reader_toolbar.dart';
import '../../state/providers.dart' show ReaderTool;
import '../settings/reading_preferences_screen.dart';
import 'pdf_paged_layout.dart';
import 'pdf_text_search.dart';

export 'pdf_text_search.dart';

part 'pdf_reader_narration.dart';
part 'pdf_reader_search.dart';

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
    this.parseContents,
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

  /// Parses the book for its contents when the user opens the list and none is cached yet; a PDF
  /// is not parsed on open (the OCR pass is costly).
  final PdfContentsLoader? parseContents;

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

class _PdfReaderScreenState extends State<PdfReaderScreen>
    implements PdfViewerParamsSource {
  late final PdfPageStore _pages = PdfPageStore(widget.prefs);

  final _pairing = NarrationPairing();
  bool? _publishedPairing;
  bool _skippedAnnounced = false;
  bool _loadingNarration = false;
  bool _narrationRetried = false;

  void _update(VoidCallback update) => setState(update);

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
    _searchFocus.dispose();
    super.dispose();
  }

  PdfHighlight? _shown;
  PdfHighlight? _found;
  bool _searching = false;
  final FocusNode _searchFocus = FocusNode();
  List<PdfHighlight> _hits = const [];
  int _hitIndex = 0;
  final _searchField = TextEditingController();

  final Map<int, List<PdfRect>> _characters = {};
  final Map<int, String> _texts = {};
  StreamSubscription<PdfTextTouch>? _touchSub;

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

  void _runTool(ReaderTool tool) {
    switch (tool) {
      case ReaderTool.appearance:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ReadingPreferencesScreen(bookId: widget.bookId),
          ),
        );
      case ReaderTool.contents:
        unawaited(_showContents());
      case ReaderTool.search:
        setState(() => _searching = true);
      case ReaderTool.footnotes:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.readerFootnotesEmpty),
          ),
        );
      case ReaderTool.listen:
        unawaited(_listenFromPage());
      case ReaderTool.voiceModels:
        break; // opened by the toolbar itself
    }
  }

  /// A tap that is not "play from here" shows or hides the controls, as in the EPUB reader.
  bool _viewerTappedOrChrome(
    BuildContext context,
    PdfViewerController controller,
    PdfViewerGeneralTapHandlerDetails details,
  ) {
    if (_viewerTapped(context, controller, details)) return true;
    if (details.type != PdfViewerGeneralTapType.tap) return false;
    _setChrome(!_chromeVisible);
    return true;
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
  /// iPhone does; a tablet and desktop windows are wide enough and page, as the Mac does.
  bool get _paged {
    if (widget.layout != ReaderLayout.paginated) return false;
    final phone =
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS) &&
        MediaQuery.sizeOf(context).shortestSide < 600;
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
      onGeneralTap: _viewerTappedOrChrome,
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
          ? PreferredSize(
              preferredSize: Size.fromHeight(
                kToolbarHeight + MediaQuery.paddingOf(context).top,
              ),
              child: ReaderToolbar(
                title: widget.title,
                bookId: widget.bookId,
                background: Theme.of(context).colorScheme.surface,
                foreground: Theme.of(context).colorScheme.onSurface,
                onBack: widget.onBack ?? () => Navigator.maybePop(context),
                applies: (tool) =>
                    tool != ReaderTool.listen ||
                    (_narration != null && widget.onListenFrom != null),
                onTool: _runTool,
              ),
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
