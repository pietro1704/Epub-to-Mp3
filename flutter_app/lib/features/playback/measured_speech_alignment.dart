import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show TextRange;

import '../../services/conversion/converter_core_json.dart';
import '../reader/reader_document_geometry.dart';

/// The measured mapping already carried by converter-core's MP3 artifacts.
class MeasuredSpeechAlignment {
  MeasuredSpeechAlignment(this.passages);
  String? _resolvedSource;
  List<_MeasuredWord> _timeline = const [];
  final List<Map<String, dynamic>> passages;
  static const maxTagBytes = 8 * 1024 * 1024;

  static Future<MeasuredSpeechAlignment> read(Uri uri) async {
    final tag = await readTag(uri);
    return tag == null ? MeasuredSpeechAlignment([]) : parse(tag);
  }

  /// The whole leading ID3 tag of a local audio file; null for any other address, a file that
  /// cannot be read and a file without a tag of a sane size.
  static Future<Uint8List?> readTag(Uri uri) async {
    if (uri.scheme != 'file') return null;
    RandomAccessFile? file;
    try {
      file = await File.fromUri(uri).open();
      final header = await file.read(10);
      if (header.length != 10 ||
          ascii.decode(header.take(3).toList(), allowInvalid: true) != 'ID3') {
        return null;
      }
      final length = _size(header, 6, syncsafe: true);
      if (length < 0 || length > maxTagBytes) return null;
      return Uint8List.fromList([...header, ...await file.read(length)]);
    } on FileSystemException {
      return null;
    } finally {
      await file?.close();
    }
  }

  static int _size(List<int> bytes, int offset, {required bool syncsafe}) {
    if (offset + 4 > bytes.length) return -1;
    var result = 0;
    for (var i = 0; i < 4; i++) {
      final byte = bytes[offset + i];
      if (syncsafe && byte > 127) return -1;
      result = (result << (syncsafe ? 7 : 8)) | byte;
    }
    return result;
  }

  /// The passages converter-core validates in a whole ID3 tag; none when it has no valid timing.
  static MeasuredSpeechAlignment parse(Uint8List bytes) =>
      MeasuredSpeechAlignment(
        ConverterCoreJson.shared.speechAlignment(bytes) ?? [],
      );

  TextRange? rangeAt(double seconds, String chapter) {
    if (!seconds.isFinite || seconds < 0 || passages.isEmpty) return null;
    if (_resolvedSource != chapter) {
      _timeline = _resolve(chapter)..sort((a, b) => a.start.compareTo(b.start));
      _resolvedSource = chapter;
    }
    var low = 0, high = _timeline.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_timeline[middle].start <= seconds) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    if (low == 0) return null;
    final active = _timeline[low - 1];
    return seconds < active.end ? active.range : null;
  }

  List<_MeasuredWord> _resolve(String chapter) {
    final source = NormalizedReaderText(chapter);
    final timeline = <_MeasuredWord>[];
    // The sentence read before a note: it holds the note reference, so it stays highlighted.
    TextRange? held;
    for (final passage in passages) {
      if (passage['version'] != 1 ||
          passage['text'] is! String ||
          passage['words'] is! List) {
        continue;
      }
      final text = passage['text'] as String;
      final words = passage['words'] as List;
      final base = passage['audioStart'] ?? 0;
      final note = passage['note'];
      if (note is Map) {
        // A narrated footnote: its text is the spoken note, not source text. The highlight stays
        // on the sentence that holds the note reference, never on the note body.
        final span = _noteSpan(note, words, base, chapter, held);
        if (span != null) timeline.add(span);
        continue;
      }
      if (base is! num ||
          !base.isFinite ||
          base < 0 ||
          words.isEmpty ||
          words.length > 20000) {
        continue;
      }
      final utterance = NormalizedReaderText(text);
      if (utterance.text.isEmpty) continue;
      int start;
      final scalar = passage['sourceOffset'];
      if (scalar is int && scalar >= 0 && scalar <= chapter.runes.length) {
        final raw = String.fromCharCodes(chapter.runes.take(scalar)).length;
        start = source.offsets.indexWhere((offset) => offset >= raw);
        if (start < 0 || !source.text.startsWith(utterance.text, start)) {
          continue;
        }
      } else if (scalar != null) {
        continue;
      } else {
        start = source.text.indexOf(utterance.text);
        if (start < 0 || source.text.indexOf(utterance.text, start + 1) >= 0) {
          continue;
        }
      }
      var previousEnd = 0.0;
      var previousLocation = 0;
      final resolved = <_MeasuredWord>[];
      var valid = true;
      bool boundary(int offset) =>
          offset >= 0 &&
          offset <= text.length &&
          (offset == text.length ||
              text.codeUnitAt(offset) < 0xdc00 ||
              text.codeUnitAt(offset) > 0xdfff);
      for (final word in words) {
        if (word is! Map) {
          valid = false;
          break;
        }
        final location = word['location'],
            count = word['length'],
            begin = word['start'],
            end = word['end'];
        if (location is! int ||
            count is! int ||
            count <= 0 ||
            !boundary(location) ||
            !boundary(location + count) ||
            begin is! num ||
            end is! num ||
            !begin.isFinite ||
            !end.isFinite ||
            begin < previousEnd - .001 ||
            end <= begin ||
            location < previousLocation) {
          valid = false;
          break;
        }
        previousEnd = end.toDouble();
        previousLocation = location + count;
        final first = utterance.offsets.indexWhere(
          (offset) => offset >= location,
        );
        final last = utterance.offsets.indexWhere(
          (offset) => offset >= location + count,
        );
        if (first >= 0 && last > first && start + last <= source.text.length) {
          resolved.add(
            _MeasuredWord(
              (base + begin).toDouble(),
              (base + end).toDouble(),
              TextRange(
                start: source.offsets[start + first],
                end: source.offsets[start + last],
              ),
            ),
          );
        }
      }
      if (valid) {
        timeline.addAll(resolved);
        if (resolved.isNotEmpty) {
          held = TextRange(
            start: resolved.first.range.start,
            end: resolved.last.range.end,
          );
        }
      }
    }
    return timeline;
  }
}

/// The whole spoken note as one timed range, or null when the metadata is invalid.
_MeasuredWord? _noteSpan(
  Map note,
  List words,
  Object base,
  String chapter,
  TextRange? held,
) {
  final first = words.isEmpty ? null : words.first,
      last = words.isEmpty ? null : words.last;
  final from = note['sourceStart'], to = note['sourceEnd'];
  if (base is! num ||
      !base.isFinite ||
      base < 0 ||
      first is! Map ||
      last is! Map ||
      first['start'] is! num ||
      last['end'] is! num ||
      from is! int ||
      to is! int ||
      from < 0 ||
      to < from ||
      to > chapter.runes.length) {
    return null;
  }
  final begin = (first['start'] as num).toDouble(),
      end = (last['end'] as num).toDouble();
  if (!begin.isFinite || !end.isFinite || begin < 0 || end <= begin) {
    return null;
  }
  int raw(int scalar) =>
      String.fromCharCodes(chapter.runes.take(scalar)).length;
  final rawEnd = raw(to);
  final TextRange range;
  if (held != null) {
    range = held;
  } else if (to == from) {
    // Nothing was read before the note: the reference itself keeps its last character highlighted.
    range = TextRange(start: rawEnd > 0 ? rawEnd - 1 : 0, end: rawEnd);
  } else {
    // The body is never highlighted while it is narrated.
    return null;
  }
  if (range.end <= range.start) return null;
  return _MeasuredWord(
    (base + begin).toDouble(),
    (base + end).toDouble(),
    range,
  );
}

class _MeasuredWord {
  _MeasuredWord(this.start, this.end, this.range);
  final double start, end;
  final TextRange range;
}
