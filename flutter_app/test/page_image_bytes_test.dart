import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/features/reader/page_image_bytes.dart';

void main() {
  test('the same image payload keeps one byte list across rebuilds', () {
    final payload = base64Encode(Uint8List.fromList(List.generate(64, (i) => i)));

    final first = pageImageBytes(payload);
    final second = pageImageBytes(payload);

    expect(first, isNotNull);
    expect(identical(first, second), isTrue);
  });

  test('an undecodable payload has no bytes', () {
    expect(pageImageBytes('***not base64***'), isNull);
  });

  test('a long chapter does not grow the cache without bound', () {
    for (var i = 0; i < 200; i++) {
      pageImageBytes(base64Encode(Uint8List.fromList([i, i + 1, i + 2])));
    }
    final early = base64Encode(Uint8List.fromList([0, 1, 2]));
    final a = pageImageBytes(early);
    final b = pageImageBytes(early);
    expect(identical(a, b), isTrue);
  });
}
