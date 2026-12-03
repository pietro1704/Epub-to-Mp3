import 'dart:convert';
import 'dart:typed_data';

/// Decodes the payload of a `data:` image URI.
///
/// `MemoryImage` is keyed by the identity of the byte list, so decoding inside a widget
/// builder adds a new image-cache entry and repeats the decode on every rebuild.
Uint8List? pageImageBytes(String base64Payload) {
  try {
    return base64Decode(base64Payload.trim());
  } on FormatException {
    return null;
  }
}
