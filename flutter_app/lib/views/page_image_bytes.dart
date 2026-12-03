import 'dart:convert';
import 'dart:typed_data';

const _capacity = 24;
final _cache = <String, Uint8List?>{};

/// Decodes the payload of a `data:` image URI.
///
/// `MemoryImage` is keyed by the identity of the byte list, so decoding inside a widget
/// builder adds a new image-cache entry and repeats the decode on every rebuild. The same
/// payload therefore keeps one byte list; the most recent few payloads stay.
Uint8List? pageImageBytes(String base64Payload) {
  if (_cache.containsKey(base64Payload)) {
    final hit = _cache.remove(base64Payload);
    _cache[base64Payload] = hit;
    return hit;
  }
  Uint8List? bytes;
  try {
    bytes = base64Decode(base64Payload.trim());
  } on FormatException {
    bytes = null;
  }
  if (_cache.length >= _capacity) _cache.remove(_cache.keys.first);
  _cache[base64Payload] = bytes;
  return bytes;
}
