import 'dart:convert';

import 'package:flutter_app/features/conversion/embedded_conversion_result.dart';
import 'package:flutter_app/features/conversion/embedded_conversion_contract.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an envelope answers its manifest', () {
    final raw = jsonEncode({
      'manifest': {
        'chapters': [
          {'sourceIndex': 1},
        ],
      },
      'audioPath': '/a.mp3',
    });
    expect(jsonDecode(decodeConversionResult(raw))['chapters'], hasLength(1));
  });

  test('an envelope without chapters fails when chapters are required', () {
    expect(
      () => decodeConversionResult(
        jsonEncode({
          'manifest': {'chapters': []},
        }),
        requireChapters: true,
      ),
      throwsA(
        isA<EmbeddedConversionFailure>().having(
          (e) => e.code,
          'code',
          'EMPTY_MANIFEST',
        ),
      ),
    );
  });

  test('without the requirement an empty manifest passes through', () {
    expect(
      decodeConversionResult('{"manifest":{"chapters":[]}}'),
      '{"chapters":[]}',
    );
  });

  test('a flat answer gives the manifest path, else the audio path', () {
    expect(
      decodeConversionResult(
        jsonEncode({'audioPath': '/a.mp3', 'manifestPath': '/m.json'}),
      ),
      '/m.json',
    );
    expect(
      decodeConversionResult(jsonEncode({'audioPath': '/a.mp3'})),
      '/a.mp3',
    );
  });

  test('a bare manifest or an unknown answer stays as it came', () {
    const bare = '{"chapters":[{"sourceIndex":0}]}';
    expect(decodeConversionResult(bare), bare);
  });
}
