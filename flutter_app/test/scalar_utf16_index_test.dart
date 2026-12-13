import 'package:flutter_app/features/reader/scalar_utf16_index.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps scalar offsets to UTF-16 and back, astral characters included', () {
    const text = 'ab😀c𝄞d';
    final index = ScalarUtf16Index.of(text);
    for (var scalar = 0; scalar <= text.runes.length; scalar++) {
      final expected = String.fromCharCodes(text.runes.take(scalar)).length;
      expect(index.utf16(scalar), expected, reason: 'scalar $scalar');
      expect(index.scalar(expected), scalar, reason: 'utf16 $expected');
    }
    expect(identical(ScalarUtf16Index.of(text), index), isTrue);
  });

  test('a long chapter is converted per tick without walking it', () {
    final text = ('Sentence 😀 number. ' * 20000);
    final watch = Stopwatch()..start();
    final index = ScalarUtf16Index.of(text);
    for (var tick = 0; tick < 5000; tick++) {
      index.utf16(100000 + tick);
      index.scalar(120000 + tick);
    }
    expect(watch.elapsedMilliseconds, lessThan(300));
  });
}
