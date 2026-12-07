import 'package:flutter/widgets.dart';

/// Keeps the reader at the size and insets it had while its chrome was shown.
///
/// On Android hiding the reader chrome also hides the status and navigation bars: the
/// window grows by the navigation bar and the top inset falls to zero (A8: 692 to 740,
/// inset 24 to 0). Laid out again at that size the page moved and the whole chapter
/// paginated again, freezing the phone for seconds on each centre tap. Like the 16e
/// (`IOSRootContainer.readerTopCompensation`), the reader keeps the geometry measured
/// with the bars shown, so the page never moves or resizes; the space the bars leave
/// shows the page colour behind.
class ReaderReservedSystemInsets extends StatefulWidget {
  const ReaderReservedSystemInsets({
    super.key,
    required this.visible,
    required this.child,
  });

  /// Whether the reader chrome (and with it the system bars) is shown.
  final bool visible;
  final Widget child;

  @override
  State<ReaderReservedSystemInsets> createState() =>
      _ReaderReservedSystemInsetsState();
}

class _ReaderReservedSystemInsetsState
    extends State<ReaderReservedSystemInsets> {
  /// Size, padding and view padding measured while the chrome was shown.
  (Size, EdgeInsets, EdgeInsets)? _reserved;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final reserved = _reserved;
        // The system bars come back a frame or two after the chrome: until the window
        // shrinks back, it is still the hidden-bars layout.
        final barsStillHidden =
            reserved != null &&
            reserved.$1.width == size.width &&
            size.height > reserved.$1.height &&
            media.padding.top < reserved.$2.top;
        if (widget.visible && !barsStillHidden) {
          _reserved = (size, media.padding, media.viewPadding);
        }
        final keep = _reserved;
        final usable =
            keep != null &&
            keep.$1.width == size.width &&
            keep.$1.height <= size.height;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: size.width,
            height: usable ? keep.$1.height : size.height,
            child: MediaQuery(
              data: usable
                  ? media.copyWith(padding: keep.$2, viewPadding: keep.$3)
                  : media,
              child: widget.child,
            ),
          ),
        );
      },
    );
  }
}
