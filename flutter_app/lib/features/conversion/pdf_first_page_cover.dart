import 'dart:convert';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

/// Width of the stored cover in pixels; the shelf card is far smaller.
const _coverWidth = 480;

/// Draws page 1 of the PDF at [path] as a base64 PNG; null for an empty or unreadable file.
Future<String?> renderPdfFirstPageCover(String path) async {
  final document = await PdfDocument.openFile(path);
  try {
    if (document.pages.isEmpty) return null;
    final page = document.pages.first;
    final height = (_coverWidth * page.height / page.width).round();
    final rendered = await page.render(
      fullWidth: _coverWidth.toDouble(),
      fullHeight: height.toDouble(),
    );
    if (rendered == null) return null;
    try {
      final image = await rendered.createImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return bytes == null ? null : base64Encode(bytes.buffer.asUint8List());
    } finally {
      rendered.dispose();
    }
  } finally {
    await document.dispose();
  }
}
