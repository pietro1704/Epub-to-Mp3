import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Where a page fold sits while a finger drags a page, in either direction.
///
/// Forward the page lifts from the right edge, backward from the left edge; the
/// fold is a vertical line under the finger and the lifted flap is the mirror of
/// the part of the page beyond it.
class PageCurlGeometry {
  PageCurlGeometry({
    required this.width,
    required double fingerX,
    required this.forward,
  }) : foldX = fingerX.clamp(0.0, width).toDouble();

  final double width;
  final bool forward;
  final double foldX;

  /// 0 = page flat, 1 = page fully turned.
  double get progress => width <= 0
      ? 0
      : (forward ? (width - foldX) / width : foldX / width).clamp(0.0, 1.0);

  /// The part of the outgoing page still lying flat, as (left, right).
  (double, double) get keptSpan => forward ? (0, foldX) : (foldX, width);

  /// Where the lifted flap lands, as (left, right), never outside the page.
  (double, double) get flapSpan {
    final reach = forward ? width - foldX : foldX;
    return forward
        ? (math.max(0, foldX - reach), foldX)
        : (foldX, math.min(width, foldX + reach));
  }
}

/// Paints [page] folded at [curl]; whatever lies beneath shows through the part
/// of the page that has been lifted.
class PageCurlPainter extends CustomPainter {
  PageCurlPainter({
    required this.page,
    required this.pixelRatio,
    required this.curl,
    required this.paper,
  });

  final ui.Image page;
  final double pixelRatio;
  final PageCurlGeometry curl;
  final Color paper;

  @override
  void paint(Canvas canvas, Size size) {
    final fold = curl.foldX;
    final (keepL, keepR) = curl.keptSpan;
    final (flapL, flapR) = curl.flapSpan;
    final src = Rect.fromLTWH(0, 0, page.width.toDouble(), page.height.toDouble());
    final dst = Offset.zero & size;

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(keepL, 0, keepR, size.height));
    canvas.drawImageRect(page, src, dst, Paint());
    canvas.restore();

    // Shadow the fold casts on the page below it.
    final shadowL = curl.forward ? fold - 28 : fold;
    final shadow = Rect.fromLTWH(shadowL, 0, 28, size.height);
    canvas.drawRect(
      shadow,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(fold, 0),
          Offset(curl.forward ? fold - 28 : fold + 28, 0),
          [const Color(0x33000000), const Color(0x00000000)],
        ),
    );

    // The flap shows the back of the page: the mirrored image, paper-tinted.
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(flapL, 0, flapR, size.height));
    canvas.translate(fold, 0);
    canvas.scale(-1, 1);
    canvas.translate(-fold, 0);
    canvas.drawImageRect(page, src, dst, Paint());
    canvas.drawRect(dst, Paint()..color = paper.withValues(alpha: .55));
    canvas.restore();
  }

  @override
  bool shouldRepaint(PageCurlPainter old) =>
      old.curl.foldX != curl.foldX ||
      old.curl.forward != curl.forward ||
      old.page != page ||
      old.paper != paper;
}
