import 'dart:typed_data';

import '../../services/conversion/converter_core_json.dart';

export '../../services/conversion/converter_core_json.dart' show ChunkAnchor;

/// The audio duration and optional source text range of one streamed MP3 file.
class StreamedChunkMetadata {
  const StreamedChunkMetadata({required this.durationSeconds, this.anchor});

  final double durationSeconds;
  final ChunkAnchor? anchor;

  /// Reads one complete chunk. A missing text tag does not affect its duration.
  static StreamedChunkMetadata? parse(
    Uint8List bytes, {
    ChunkAnchor? Function(Uint8List tag)? readAnchor,
  }) {
    final audioStart = _leadingTagLength(bytes);
    if (audioStart == null) return null;
    final duration = _audioDuration(bytes, audioStart);
    if (duration == null) return null;
    return StreamedChunkMetadata(
      durationSeconds: duration,
      anchor: audioStart == 0
          ? null
          : readAnchor?.call(Uint8List.sublistView(bytes, 0, audioStart)),
    );
  }
}

/// The length of the leading ID3v2 tag, 0 without one, null when truncated.
int? _leadingTagLength(Uint8List bytes) {
  if (bytes.length < 3 ||
      bytes[0] != 0x49 ||
      bytes[1] != 0x44 ||
      bytes[2] != 0x33) {
    return 0;
  }
  if (bytes.length < 10) return null;
  var size = 0;
  for (var index = 6; index < 10; index++) {
    if (bytes[index] > 127) return null;
    size = (size << 7) | bytes[index];
  }
  return 10 + size <= bytes.length ? 10 + size : null;
}

const _mpeg1Bitrates = [
  0,
  32,
  40,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  160,
  192,
  224,
  256,
  320,
];
const _mpeg2Bitrates = [
  0,
  8,
  16,
  24,
  32,
  40,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  144,
  160,
];
const _sampleRates = [44100, 48000, 32000];

double? _audioDuration(Uint8List bytes, int start) {
  final data = ByteData.sublistView(bytes);
  var offset = start;
  var samples = 0;
  int? sampleRate;
  while (offset < bytes.length) {
    if (bytes.length - offset < 4) return null;
    final header = data.getUint32(offset);
    final version = (header >> 19) & 3;
    final layer = (header >> 17) & 3;
    final bitrateIndex = (header >> 12) & 15;
    final sampleRateIndex = (header >> 10) & 3;
    if ((header & 0xFFE00000) != 0xFFE00000 ||
        version == 1 ||
        layer != 1 ||
        bitrateIndex == 0 ||
        bitrateIndex == 15 ||
        sampleRateIndex == 3) {
      return null;
    }
    final mpeg1 = version == 3;
    final rate =
        _sampleRates[sampleRateIndex] >>
        (mpeg1
            ? 0
            : version == 2
            ? 1
            : 2);
    if (sampleRate != null && sampleRate != rate) return null;
    sampleRate = rate;
    final samplesPerFrame = mpeg1 ? 1152 : 576;
    final kbps = (mpeg1 ? _mpeg1Bitrates : _mpeg2Bitrates)[bitrateIndex];
    final padding = (header >> 9) & 1;
    final frameLength = (samplesPerFrame ~/ 8) * kbps * 1000 ~/ rate + padding;
    final end = offset + frameLength;
    if (end > bytes.length) return null;
    if (offset != start ||
        !_isDurationFrame(data, offset, end, header, mpeg1)) {
      samples += samplesPerFrame;
    }
    offset = end;
  }
  return samples == 0 || sampleRate == null ? null : samples / sampleRate;
}

bool _isDurationFrame(
  ByteData data,
  int offset,
  int end,
  int header,
  bool mpeg1,
) {
  final mono = (header >> 6) & 3 == 3;
  final sideInfo = mpeg1 ? (mono ? 17 : 32) : (mono ? 9 : 17);
  final crcLength = (header >> 16) & 1 == 0 ? 2 : 0;
  final markerOffset = offset + 4 + crcLength + sideInfo;
  if (markerOffset + 4 > end) return false;
  final marker = data.getUint32(markerOffset);
  return marker == 0x496E666F || marker == 0x58696E67; // Info / Xing
}
