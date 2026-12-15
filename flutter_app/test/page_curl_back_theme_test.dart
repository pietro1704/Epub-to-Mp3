import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_app/features/reader/page_curl.dart';
import 'package:flutter_test/flutter_test.dart';

const _dark = Color(0xFF101010);
const _ink = Color(0xFFE8E8E8);

Future<ui.Image> _page(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..color = _dark,
  );
  // Light text on the right third, so its mirror lands on the flap.
  canvas.drawRect(const Rect.fromLTWH(130, 20, 60, 10), Paint()..color = _ink);
  return recorder.endRecording().toImage(w, h);
}

Future<List<int>> _paint(ui.Image page, Color paper, double fingerX) async {
  const w = 200, h = 100;
  final recorder = ui.PictureRecorder();
  PageCurlPainter(
    page: page,
    pixelRatio: 1,
    curl: PageCurlGeometry(
      width: w.toDouble(),
      fingerX: fingerX,
      forward: true,
    ),
    paper: paper,
  ).paint(Canvas(recorder), const Size(200, 100));
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData();
  return data!.buffer.asUint8List();
}

int _luma(List<int> rgba, int x, int y) {
  final i = (y * 200 + x) * 4;
  return (rgba[i] * 299 + rgba[i + 1] * 587 + rgba[i + 2] * 114) ~/ 1000;
}

void main() {
  test('in a dark theme the back of the lifted page is dark with mirrored text, never white', () async {
    final page = await _page(200, 100);
    final pixels = await _paint(page, _dark, 100);
    var brightest = 0;
    for (var y = 0; y < 100; y++) {
      for (var x = 0; x < 100; x++) {
        final l = _luma(pixels, x, y);
        if (l > brightest) brightest = l;
      }
    }
    // The flap lies left of a forward fold; no pixel of it may approach white.
    expect(brightest, lessThan(0xE0));
    // The mirrored text is still there: some flap pixel is brighter than the paper.
    expect(brightest, greaterThan(0x30));
  });
}
