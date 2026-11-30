import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_app/features/playback/streamed_chunk_metadata.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _fixture(String name) =>
    File('../tests/fixtures/audio/$name').readAsBytesSync();

Uint8List _tag() => Uint8List.fromList([
  0x49, 0x44, 0x33, // ID3
  3, 0, 0, 0, 0, 0, 4,
  0, 0, 0, 0, // padding
]);

void main() {
  test('reads whole leading ID3 tag once and counts the MPEG samples', () {
    final tag = _tag();
    final bytes = Uint8List.fromList([
      ...tag,
      ..._fixture('mono-24000-48k.mp3'),
    ]);
    var reads = 0;
    final metadata = StreamedChunkMetadata.parse(
      bytes,
      readAnchor: (leadingTag) {
        reads++;
        expect(leadingTag, tag);
        return const ChunkAnchor(sourceOffset: 42, sourceLength: 17);
      },
    );
    expect(reads, 1);
    expect(metadata?.anchor?.sourceOffset, 42);
    expect(metadata?.anchor?.sourceLength, 17);
    expect(metadata?.durationSeconds, closeTo(13 * 576 / 24000, 1e-9));
  });

  test('counts the duration of variable-bitrate chunks with no anchor', () {
    final metadata = StreamedChunkMetadata.parse(
      _fixture('mono-24000-vbr-no-xing.mp3'),
      readAnchor: (_) => fail('Untagged chunks should skip the FFI reader'),
    );
    expect(metadata?.anchor, isNull);
    expect(metadata?.durationSeconds, closeTo(44 * 576 / 24000, 1e-9));
  });

  test('keeps the duration when converter-core finds no anchor', () {
    final metadata = StreamedChunkMetadata.parse(
      Uint8List.fromList([..._tag(), ..._fixture('mono-24000-48k.mp3')]),
      readAnchor: (_) => null,
    );
    expect(metadata?.anchor, isNull);
    expect(metadata?.durationSeconds, closeTo(13 * 576 / 24000, 1e-9));
  });

  test('does not count the leading Info frame as audio', () {
    final metadata = StreamedChunkMetadata.parse(
      _fixture('mono-24000-48k-info.mp3'),
    );
    expect(metadata?.durationSeconds, closeTo(44 * 576 / 24000, 1e-9));
  });

  test('counts padded MPEG-1 and MPEG-2.5 Layer III frames', () {
    // MPEG-1: 128 kbps, 44.1 kHz, padded. MPEG-2.5: 64 kbps, 12 kHz.
    final mpeg1 = Uint8List(418)..setAll(0, [0xFF, 0xFB, 0x92, 0xC4]);
    final mpeg25 = Uint8List(384)..setAll(0, [0xFF, 0xE3, 0x84, 0xC4]);
    expect(
      StreamedChunkMetadata.parse(mpeg1)?.durationSeconds,
      closeTo(1152 / 44100, 1e-9),
    );
    expect(
      StreamedChunkMetadata.parse(mpeg25)?.durationSeconds,
      closeTo(576 / 12000, 1e-9),
    );
  });

  test('rejects incomplete tags and audio frames instead of drifting', () {
    final bytes = _fixture('mono-24000-48k.mp3');
    for (final invalid in [
      _tag().sublist(0, 8),
      _tag().sublist(0, 12),
      _tag(),
      Uint8List(0),
      bytes.sublist(0, bytes.length - 1),
    ]) {
      expect(
        StreamedChunkMetadata.parse(
          invalid,
          readAnchor: (_) => fail('Incomplete chunks should skip FFI'),
        ),
        isNull,
      );
    }
  });
}
