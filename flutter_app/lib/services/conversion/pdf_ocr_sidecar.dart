import 'dart:convert';
import 'dart:io';

/// The OCR sidecar next to a PDF (`<pdf>.ocr.json`, written by the Rust core), parsed once per
/// document instead of once per page. A sidecar rewritten since it was parsed (more pages
/// recognised, word boxes added) is read again, judged by its modification time and size.
class PdfOcrSidecar {
  PdfOcrSidecar._();

  /// A few open documents; the reader shows one at a time.
  static const _capacity = 4;
  static final _cache = <String, ({DateTime modified, int size, Map map})>{};

  /// The parsed sidecar of [pdfPath]. Throws, like reading the file, when it is missing or
  /// unreadable. Callers only read the returned map.
  static Map read(String pdfPath) {
    final path = '$pdfPath.ocr.json';
    final stat = FileStat.statSync(path);
    if (stat.type == FileSystemEntityType.notFound) {
      _cache.remove(path);
      throw FileSystemException('No OCR sidecar', path);
    }
    final hit = _cache.remove(path);
    if (hit != null && hit.modified == stat.modified && hit.size == stat.size) {
      _cache[path] = hit;
      return hit.map;
    }
    final map = jsonDecode(File(path).readAsStringSync()) as Map;
    _cache[path] = (modified: stat.modified, size: stat.size, map: map);
    if (_cache.length > _capacity) _cache.remove(_cache.keys.first);
    return map;
  }
}
