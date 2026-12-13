import 'package:flutter/foundation.dart';
import 'package:flutter_app/features/reader/pdf_text_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the same narrated range is one highlight, so a tick on it repaints nothing', () {
    const first = PdfHighlight(3, 10, 40);
    const same = PdfHighlight(3, 10, 40);
    expect(first, same);
    expect(first.hashCode, same.hashCode);
    expect(first, isNot(const PdfHighlight(3, 10, 41)));
    expect(first, isNot(const PdfHighlight(3, 10, 40, measured: true)));

    var notified = 0;
    final notifier = ValueNotifier<PdfHighlight?>(first)
      ..addListener(() => notified++);
    notifier.value = PdfHighlight(3, 10, 40);
    expect(notified, 0);
  });
}
