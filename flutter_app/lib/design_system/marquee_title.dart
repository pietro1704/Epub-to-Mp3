import 'dart:async';

import 'package:flutter/material.dart';

/// One line of text that scrolls itself back and forth when it does not fit.
/// With Reduce Motion it stays still and ends in an ellipsis.
class MarqueeTitle extends StatefulWidget {
  const MarqueeTitle(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  State<MarqueeTitle> createState() => _MarqueeTitleState();
}

class _MarqueeTitleState extends State<MarqueeTitle> {
  static const _rest = Duration(seconds: 2);
  static const _pixelsPerSecond = 30.0;
  final _scroll = ScrollController();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  /// Waits, then scrolls to the other end; short titles have nowhere to go.
  void _schedule() {
    _timer = Timer(_rest, () async {
      if (!mounted) return;
      if (_scroll.hasClients && _scroll.position.maxScrollExtent > 0) {
        final end = _scroll.position.maxScrollExtent;
        final target = _scroll.offset < end ? end : 0.0;
        await _scroll.animateTo(
          target,
          duration: Duration(
            milliseconds: (end / _pixelsPerSecond * 1000).ceil(),
          ),
          curve: Curves.linear,
        );
      }
      if (mounted) _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final text = Text(
      widget.text,
      style: widget.style,
      maxLines: 1,
      softWrap: false,
      overflow: still ? TextOverflow.ellipsis : null,
    );
    if (still) return text;
    return SingleChildScrollView(
      key: const ValueKey('fullPlayer.marquee'),
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: text,
    );
  }
}
