part of 'pdf_reader_screen.dart';

/// Narration over the PDF: following the spoken sentence, its highlight, touches that
/// offer "Play from here" and where listening starts.
extension _PdfReaderNarration on _PdfReaderScreenState {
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
    // The same range again repaints nothing: only a changed highlight invalidates the viewer.
    if (highlight != previous &&
        _controller.isReady &&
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

  Future<void> _refreshOcrWordBoxes() async {
    final repaired = await widget.repairOcrWordBoxes?.call(widget.filePath);
    if (!mounted || repaired == null || repaired == 0) return;
    // A search or narration may already have requested boxes during repair.
    _characters.removeWhere((_, rectangles) => rectangles.isEmpty);
    if (_controller.isReady) _controller.invalidate();
  }

  /// A long press on the native viewer; true when it landed on text and was used. A plain tap
  /// only shows or hides the controls, as on the iPhone.
  bool _viewerTapped(
    BuildContext context,
    PdfViewerController controller,
    PdfViewerGeneralTapHandlerDetails details,
  ) {
    final longPress = details.type == PdfViewerGeneralTapType.longPress;
    if (!longPress) return false;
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

  /// Offers "Play from here" at the start of the long-pressed word; a long press on text the
  /// narration does not carry says why it cannot play. A tap never offers it.
  bool _touched(PdfTextTouch touch) {
    if (!touch.longPress) return false;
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

  Future<void> _loadNarration() async {
    _loadingNarration = true;
    try {
      final map = await widget.loadNarration?.call();
      if (mounted && map != null) {
        _update(() => _narration = map);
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
}
