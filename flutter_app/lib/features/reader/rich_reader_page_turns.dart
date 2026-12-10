part of 'rich_reader_surface.dart';

/// Taps, swipes and page turns, with the outgoing page drawn over the incoming one.
extension _RichReaderPageTurns on _RichReaderSurfaceState {
  bool _isLinkAt(PointerEvent event) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, event.position, event.viewId);
    return result.path.any((entry) {
      final target = entry.target;
      return target is TextSpan && target.recognizer != null;
    });
  }

  /// A single tap on the page: the centre toggles the chrome, the sides turn the page.
  void _tapAt(Offset position, double width) {
    if (!_paginated && !_screenTurns) {
      widget.onCenterTap?.call();
      return;
    }
    final x = position.dx / width;
    if (x < .2) {
      _turn(false);
    } else if (x > .8) {
      _turn(true);
    } else {
      widget.onCenterTap?.call();
    }
  }

  /// Whether a finger lifted at [up] after going down at [down] was a quick sideways swipe.
  ///
  /// Read from raw pointers like the tap: on Android the [SelectionArea] touch recognizer
  /// (TapAndHorizontalDrag, eager on that platform) won the horizontal drag arena, so a
  /// drag recognizer never turned the page on the A8 (2026-12-06). A held press that then
  /// moves (more than [kLongPressTimeout]) extends a selection instead; a mouse drag
  /// selects text, as on macOS.
  bool _isSwipe((Offset, Duration) down, PointerUpEvent up) {
    if (!_paginated && !_screenTurns) return false;
    if (up.kind == PointerDeviceKind.mouse) return false;
    if (_swipeWindow?.isActive != true) return false;
    final delta = up.localPosition - down.$1;
    return delta.dx.abs() >= _swipeDistance && delta.dx.abs() > delta.dy.abs() * 1.5;
  }

  static const _swipeDistance = 40.0;

  /// The text recognizer also took the swipe as a selection drag; a page turn keeps no selection.
  void _dropSwipeSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final region = _selectionChild.currentContext
          ?.findAncestorStateOfType<SelectableRegionState>();
      region
        ?..clearSelection()
        ..hideToolbar();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// A sideways swipe turns the page when paginated; in per-chapter scrolling it goes to the neighbouring chapter.
  void _sideSwipe(bool forward) {
    if (_paginated) {
      _turn(forward);
      return;
    }
    _pairing.suspendAfterManualTurn();
    if (forward) {
      widget.onNextChapter?.call();
    } else {
      widget.onPreviousChapter?.call();
    }
    widget.onAutoHideChrome?.call();
  }

  void _turn(bool forward) {
    _pairing.suspendAfterManualTurn();
    _forceFollow = false;
    final pages = _pages;
    if ((pages.isEmpty || !_paginated) && _scroll.hasClients) {
      // Fell back to scrolling (a fragment taller than the page, Apple #1391):
      // an edge tap moves one screen with a line of overlap; only at either
      // end does it go to the neighbouring chapter.
      final position = _scroll.position;
      final line = (widget.bodyStyle.fontSize ?? 18) *
          (widget.bodyStyle.height ?? 1.5);
      final step = math.max(_height - line, _height / 2);
      final atEnd = forward
          ? _scroll.offset >= position.maxScrollExtent - 0.5
          : _scroll.offset <= position.minScrollExtent + 0.5;
      if (atEnd) {
        if (forward) {
          widget.onNextChapter?.call();
        } else {
          widget.onPreviousChapter?.call();
        }
      } else {
        _scroll.jumpTo((_scroll.offset + (forward ? step : -step))
            .clamp(position.minScrollExtent, position.maxScrollExtent));
      }
      widget.onAutoHideChrome?.call();
      return;
    }
    final target = forward
        ? pages.where((offset) => offset > _offset + 0.5).firstOrNull
        : pages.reversed.where((offset) => offset < _offset - 0.5).firstOrNull;
    if (target == null) {
      if (forward) {
        widget.onNextChapter?.call();
      } else {
        widget.onPreviousChapter?.call();
      }
    } else if (_scroll.hasClients) {
      _goToPage(target.clamp(0, _scroll.position.maxScrollExtent).toDouble(), forward);
    }
    widget.onAutoHideChrome?.call();
  }

  void _clearOutgoing() {
    _outgoing?.dispose();
    _outgoing = null;
  }

  /// Moves to another page, animating the outgoing page away like the 16e
  /// (flip or slide) unless the style is Normal or motion is reduced.
  void _goToPage(double target, bool forward) {
    final style = widget.settings.readerPageTurnStyle;
    final boundary = _pageKey.currentContext?.findRenderObject();
    if (style == 'none' ||
        MediaQuery.disableAnimationsOf(context) ||
        boundary is! RenderRepaintBoundary ||
        !boundary.hasSize) {
      _scroll.jumpTo(target);
      return;
    }
    final snapshot = boundary.toImageSync(
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    _scroll.jumpTo(target);
    _update(() {
      _clearOutgoing();
      _outgoing = snapshot;
      _outgoingForward = forward;
      _outgoingStyle = style;
    });
    _turnAnimation.forward(from: 0);
  }

  Widget _withTurnOverlay(Widget page, Size size) {
    final image = _outgoing;
    if (image == null) return page;
    return Stack(
      children: [
        page,
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(
              child: AnimatedBuilder(
                animation: _turnAnimation,
                builder: (context, _) {
                  final t = Curves.easeInOut.transform(_turnAnimation.value);
                  final old = RawImage(
                    image: image,
                    scale: MediaQuery.devicePixelRatioOf(context),
                    width: size.width,
                    height: size.height,
                    fit: BoxFit.fill,
                  );
                  if (_outgoingStyle == 'slide') {
                    return Transform.translate(
                      offset: Offset((_outgoingForward ? -1 : 1) * size.width * t, 0),
                      child: old,
                    );
                  }
                  return Transform(
                    alignment: _outgoingForward ? Alignment.centerLeft : Alignment.centerRight,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0012)
                      ..rotateY((_outgoingForward ? -1 : 1) * math.pi / 2 * t),
                    child: Opacity(opacity: 1 - .4 * t, child: old),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
