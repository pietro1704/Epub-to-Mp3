import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

/// Pages side by side, so far apart that only the page being read can be on screen.
PdfPageLayout pdfPagedLayout(List<PdfPage> pages, PdfViewerParams params) {
  final widest = pages.fold(0.0, (v, page) => max(v, page.width));
  final tallest = pages.fold(0.0, (v, page) => max(v, page.height));
  final gap = 4 * max(widest, tallest);
  final height = tallest + params.margin * 2;
  final rects = <Rect>[];
  var x = params.margin;
  for (final page in pages) {
    rects.add(
      Rect.fromLTWH(x, (height - page.height) / 2, page.width, page.height),
    );
    x += page.width + gap;
  }
  return PdfPageLayout(
    pageLayouts: rects,
    documentSize: Size(x - gap + params.margin, height),
  );
}

/// Holds the view on the page nearest its centre: a zoomed page pans within its own
/// bounds, and a page smaller than the view is centred.
Matrix4 pdfClampToPage(Matrix4 matrix, Size view, PdfPageLayout layout) {
  final zoom = matrix.storage[0];
  if (zoom <= 0 || layout.pageLayouts.isEmpty) return matrix;
  final centre = Offset(
    (view.width / 2 - matrix.storage[12]) / zoom,
    (view.height / 2 - matrix.storage[13]) / zoom,
  );
  double distance(Rect r) => (r.center.dx - centre.dx).abs();
  final page = layout.pageLayouts.reduce(
    (a, b) => distance(a) <= distance(b) ? a : b,
  );
  double held(double at, double from, double to, double half) =>
      to - from <= half * 2
      ? (from + to) / 2
      : at.clamp(from + half, to - half).toDouble();
  final x = held(centre.dx, page.left, page.right, view.width / 2 / zoom);
  final y = held(centre.dy, page.top, page.bottom, view.height / 2 / zoom);
  return matrix.clone()
    ..setTranslationRaw(
      view.width / 2 - x * zoom,
      view.height / 2 - y * zoom,
      0,
    );
}

/// The page step of a fling: +1 to the next page, -1 to the previous one, 0 for none.
int pdfSwipeStep(Offset velocity) {
  if (velocity.dx.abs() < 300 || velocity.dx.abs() <= velocity.dy.abs()) return 0;
  return velocity.dx < 0 ? 1 : -1;
}
