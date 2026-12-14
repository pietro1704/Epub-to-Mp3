
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_app/features/reader/page_curl.dart';

void main() {
  test('forward: fold follows the finger and the flap lands left of it', () {
    final curl = PageCurlGeometry(width: 800, fingerX: 500, forward: true);
    expect(curl.foldX, 500);
    expect(curl.keptSpan, (0.0, 500.0));
    // Source x in [500, 800] mirrors to [200, 500].
    expect(curl.flapSpan, (200.0, 500.0));
  });

  test('backward: fold follows the finger from the left edge', () {
    final curl = PageCurlGeometry(width: 800, fingerX: 300, forward: false);
    expect(curl.foldX, 300);
    expect(curl.keptSpan, (300.0, 800.0));
    expect(curl.flapSpan, (300.0, 600.0));
  });

  test('flap never leaves the page and progress is clamped', () {
    final far = PageCurlGeometry(width: 800, fingerX: -50, forward: true);
    expect(far.foldX, 0);
    expect(far.flapSpan.$1, 0);
    expect(PageCurlGeometry(width: 800, fingerX: 900, forward: true).progress, 0);
    expect(PageCurlGeometry(width: 800, fingerX: 0, forward: true).progress, 1);
    expect(PageCurlGeometry(width: 800, fingerX: 800, forward: false).progress, 1);
  });
}
