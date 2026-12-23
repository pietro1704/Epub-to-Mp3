import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// A sideways swipe over reader text, reported as its velocity in pixels per second.
///
/// Touch is read from raw pointers, as in the rich reader: on Android the recognizer of a
/// [SelectableRegion] takes the horizontal drag before an ancestor [GestureDetector] can. The
/// drag recognizer stays in the arena, so a touch swipe never scrolls vertically, and it
/// reports a mouse or trackpad swipe (a mouse drag over selectable text selects it).
class ReaderSwipeDetector extends StatefulWidget {
  const ReaderSwipeDetector({
    super.key,
    required this.onSwipe,
    required this.child,
    this.behavior = HitTestBehavior.deferToChild,
  });

  final ValueChanged<Offset> onSwipe;
  final Widget child;
  final HitTestBehavior behavior;

  @override
  State<ReaderSwipeDetector> createState() => _ReaderSwipeDetectorState();
}

class _ReaderSwipeDetectorState extends State<ReaderSwipeDetector> {
  static const _distance = 40.0;

  PointerDownEvent? _down;
  VelocityTracker? _velocity;
  bool _raw = false;

  void _up(PointerUpEvent event) {
    final down = _down;
    _down = null;
    // A held press that then moves extends a selection instead.
    if (down == null ||
        down.pointer != event.pointer ||
        event.timeStamp - down.timeStamp >= kLongPressTimeout ||
        (event.position.dx - down.position.dx).abs() < _distance) {
      return;
    }
    widget.onSwipe(_velocity!.getVelocity().pixelsPerSecond);
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: widget.behavior,
    onPointerDown: (event) {
      _raw = event.kind != PointerDeviceKind.mouse;
      if (!_raw) return;
      _down = event;
      _velocity = VelocityTracker.withKind(event.kind)
        ..addPosition(event.timeStamp, event.position);
    },
    onPointerMove: (event) =>
        _velocity?.addPosition(event.timeStamp, event.position),
    onPointerPanZoomStart: (_) => _raw = false,
    onPointerCancel: (_) => _down = null,
    onPointerUp: _up,
    child: GestureDetector(
      behavior: widget.behavior,
      onHorizontalDragEnd: (details) {
        if (!_raw) widget.onSwipe(details.velocity.pixelsPerSecond);
      },
      child: widget.child,
    ),
  );
}
