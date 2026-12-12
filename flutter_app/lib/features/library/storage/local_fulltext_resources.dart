import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../../models/ebook_fulltext.dart';

/// Resources up to this many decoded bytes stay inline in the JSON payload.
const int kInlineResourceLimitBytes = 32 * 1024;

/// Upper bound of decoded payload text the process-warm cache may retain.
const int kFulltextMemoryCostLimitBytes = 64 * 1024 * 1024;

/// Maximum number of books kept in the process-warm fulltext cache.
const int kFulltextMemoryEntryLimit = 2;

/// Extension of the per-book content-addressed resource directory beside `<book>.json`.
const String kFulltextResourceDirExtension = 'resources';

/// URI scheme used inside chapter HTML/CSS for externalized book resources.
const String kFulltextResourceUriScheme = 'fulltext-resource';

final RegExp _alnumPattern = RegExp(r'^[A-Za-z0-9]+$');
final RegExp _sha256HexPattern = RegExp(r'^[0-9a-fA-F]{64}$');
final RegExp _resourceUriPattern = RegExp(
  r'fulltext-resource://([A-Za-z0-9]+\.resources/[0-9a-fA-F]{64})',
);

/// Sanitizes [bookId] into the alphanumeric filename stem shared by `<book>.json`
/// and `<book>.resources/`. Returns `null` when nothing alphanumeric remains.
String? sanitizeFulltextBookId(String bookId) {
  final safe = bookId.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  return safe.isEmpty ? null : safe;
}

/// Content-addressed URI stored inside HTML/CSS for an externalized resource.
String fulltextResourceUri(String safeBookId, String sha256Hex) =>
    '$kFulltextResourceUriScheme://$safeBookId.$kFulltextResourceDirExtension/$sha256Hex';

/// Parses and validates a resource reference (`<safe>.resources/<sha256>` or
/// `fulltext-resource://<safe>.resources/<sha256>`). Returns `null` for any
/// malformed or escaping path (e.g. `..`, extra slashes, non-hex digest).
({String folder, String name})? parseFulltextResourcePath(
  String uriOrRelativePath,
) {
  const prefix = '$kFulltextResourceUriScheme://';
  final relative = uriOrRelativePath.startsWith(prefix)
      ? uriOrRelativePath.substring(prefix.length)
      : uriOrRelativePath;
  final parts = relative.split('/');
  if (parts.length != 2) return null;
  final folder = parts[0];
  final name = parts[1];
  const suffix = '.$kFulltextResourceDirExtension';
  if (!folder.endsWith(suffix)) return null;
  final book = folder.substring(0, folder.length - suffix.length);
  if (book.isEmpty || !_alnumPattern.hasMatch(book)) return null;
  if (!_sha256HexPattern.hasMatch(name)) return null;
  return (folder: folder, name: name.toLowerCase());
}

/// Resolves [uriOrRelativePath] strictly inside [cacheDirectory], or returns `null`.
File? resolveFulltextResourceFile(
  Directory cacheDirectory,
  String uriOrRelativePath,
) {
  final parsed = parseFulltextResourcePath(uriOrRelativePath);
  if (parsed == null) return null;
  return File('${cacheDirectory.path}/${parsed.folder}/${parsed.name}');
}

/// Writes [bytes] atomically into `<cacheDirectory>/<safeBookId>.resources/<sha256>`
/// if not already present, and returns its `fulltext-resource://` URI.
String writeContentAddressedResourceSync(
  Directory cacheDirectory,
  String safeBookId,
  List<int> bytes,
) {
  final digest = sha256.convert(bytes).toString();
  final resourceDir = Directory(
    '${cacheDirectory.path}/$safeBookId.$kFulltextResourceDirExtension',
  );
  if (!resourceDir.existsSync()) {
    resourceDir.createSync(recursive: true);
  }
  final target = File('${resourceDir.path}/$digest');
  if (!target.existsSync()) {
    final tmp = File(
      '${target.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      tmp.writeAsBytesSync(bytes, flush: true);
      tmp.renameSync(target.path);
    } catch (_) {
      if (tmp.existsSync()) {
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
      if (!target.existsSync()) rethrow;
    }
  }
  return fulltextResourceUri(safeBookId, digest);
}

bool _isBase64OrWhitespaceCodeUnit(int c) =>
    (c >= 0x41 && c <= 0x5A) || // A-Z
    (c >= 0x61 && c <= 0x7A) || // a-z
    (c >= 0x30 && c <= 0x39) || // 0-9
    c == 0x2B || // +
    c == 0x2F || // /
    c == 0x3D || // =
    c == 0x20 || // space
    c == 0x0A || // \n
    c == 0x0D || // \r
    c == 0x09; // \t

/// Finds the end offset of a `data:...;base64,<payload>` starting at [start],
/// or returns `null` if [start] is not a valid base64 data URI.
({int payloadStart, int end})? _findDataUriBounds(String input, int start) {
  final marker = input.indexOf(';base64,', start + 5);
  if (marker < 0 || marker - start > 80) return null;
  final slash = input.indexOf('/', start + 5);
  if (slash < 0 || slash > marker) return null;
  final payloadStart = marker + ';base64,'.length;
  if (start > 0) {
    final prev = input.codeUnitAt(start - 1);
    if (prev == 0x22 || prev == 0x27) {
      final quote = prev == 0x22 ? '"' : "'";
      final close = input.indexOf(quote, payloadStart);
      if (close > payloadStart) {
        return (payloadStart: payloadStart, end: close);
      }
    }
  }
  var end = payloadStart;
  while (end < input.length &&
      _isBase64OrWhitespaceCodeUnit(input.codeUnitAt(end))) {
    end++;
  }
  return end > payloadStart ? (payloadStart: payloadStart, end: end) : null;
}

bool _stringHasLargeInlineResource(String? value) {
  if (value == null) return false;
  var cursor = 0;
  while (cursor < value.length) {
    final start = value.indexOf('data:', cursor);
    if (start < 0) return false;
    final bounds = _findDataUriBounds(value, start);
    if (bounds == null) {
      cursor = start + 5;
      continue;
    }
    final payloadLength = bounds.end - bounds.payloadStart;
    if ((payloadLength ~/ 4) * 3 > kInlineResourceLimitBytes) return true;
    cursor = bounds.end;
  }
  return false;
}

/// Whether any chapter in [payload] contains an inline `data:` URI larger than
/// [kInlineResourceLimitBytes].
bool hasInlineLargeResources(EbookFulltext payload) {
  for (final chapter in payload.chapters) {
    if (_stringHasLargeInlineResource(chapter.html) ||
        _stringHasLargeInlineResource(chapter.css)) {
      return true;
    }
  }
  return false;
}

List<int> _decodeBase64Fast(String encoded) {
  try {
    return base64Decode(encoded);
  } on FormatException {
    return base64Decode(encoded.replaceAll(RegExp(r'\s+'), ''));
  }
}

String _externalizeStringSync(
  String input,
  Directory cacheDirectory,
  String safeBookId,
) {
  if (!_stringHasLargeInlineResource(input)) return input;
  final out = StringBuffer();
  var cursor = 0;
  while (cursor < input.length) {
    final start = input.indexOf('data:', cursor);
    if (start < 0) {
      out.write(input.substring(cursor));
      break;
    }
    final bounds = _findDataUriBounds(input, start);
    if (bounds == null) {
      out.write(input.substring(cursor, start + 5));
      cursor = start + 5;
      continue;
    }
    final payloadLength = bounds.end - bounds.payloadStart;
    if ((payloadLength ~/ 4) * 3 <= kInlineResourceLimitBytes) {
      out.write(input.substring(cursor, bounds.end));
      cursor = bounds.end;
      continue;
    }
    out.write(input.substring(cursor, start));
    try {
      final bytes = _decodeBase64Fast(
        input.substring(bounds.payloadStart, bounds.end),
      );
      if (bytes.length <= kInlineResourceLimitBytes) {
        out.write(input.substring(start, bounds.end));
      } else {
        out.write(
          writeContentAddressedResourceSync(cacheDirectory, safeBookId, bytes),
        );
      }
    } catch (_) {
      // A resource that cannot be decoded or written stays inline.
      out.write(input.substring(start, bounds.end));
    }
    cursor = bounds.end;
  }
  return out.toString();
}

/// Moves inline resources larger than [kInlineResourceLimitBytes] in [payload]
/// into content-addressed files under [cacheDirectory].
EbookFulltext externalizeFulltextResourcesSync(
  EbookFulltext payload,
  Directory cacheDirectory,
  String safeBookId,
) {
  if (!hasInlineLargeResources(payload)) return payload;
  final chapters = [
    for (final chapter in payload.chapters)
      chapter.copyWith(
        html: chapter.html == null
            ? null
            : _externalizeStringSync(chapter.html!, cacheDirectory, safeBookId),
        css: chapter.css == null
            ? null
            : _externalizeStringSync(chapter.css!, cacheDirectory, safeBookId),
      ),
  ];
  return payload.copyWith(chapters: chapters);
}

void _collectResourcePaths(String? text, Set<String> out) {
  if (text == null || !text.contains('$kFulltextResourceUriScheme://')) return;
  for (final match in _resourceUriPattern.allMatches(text)) {
    final parsed = parseFulltextResourcePath(match.group(1)!);
    if (parsed != null) out.add('${parsed.folder}/${parsed.name}');
  }
}

/// All `<book>.resources/<sha256>` relative paths referenced by [payload].
Set<String> referencedResourcePaths(EbookFulltext payload) {
  final paths = <String>{};
  for (final chapter in payload.chapters) {
    _collectResourcePaths(chapter.html, paths);
    _collectResourcePaths(chapter.css, paths);
  }
  return paths;
}

/// True when every externalized resource referenced by [payload] exists on disk.
bool allReferencedResourcesExistSync(
  Directory cacheDirectory,
  EbookFulltext payload,
) {
  for (final relative in referencedResourcePaths(payload)) {
    final file = resolveFulltextResourceFile(cacheDirectory, relative);
    if (file == null || !file.existsSync()) return false;
  }
  return true;
}

/// Removes files inside `<cacheDirectory>/<safeBookId>.resources/` not in
/// [keptRelativePaths], and removes the directory itself when empty.
void pruneUnreferencedResourcesSync(
  Directory cacheDirectory,
  String safeBookId,
  Set<String> keptRelativePaths,
) {
  final folder = '$safeBookId.$kFulltextResourceDirExtension';
  final resourceDir = Directory('${cacheDirectory.path}/$folder');
  if (!resourceDir.existsSync()) return;
  final keptNames = <String>{
    for (final relative in keptRelativePaths)
      if (relative.startsWith('$folder/'))
        relative.substring(folder.length + 1),
  };
  for (final entity in resourceDir.listSync()) {
    final name = entity.uri.pathSegments.lastWhere(
      (segment) => segment.isNotEmpty,
      orElse: () => '',
    );
    if (!keptNames.contains(name.toLowerCase())) {
      try {
        entity.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
  if (keptNames.isEmpty) {
    try {
      resourceDir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

/// Total bytes of files stored in [resourceDir], or `0` if absent.
int resourceDirectoryBytesSync(Directory resourceDir) {
  if (!resourceDir.existsSync()) return 0;
  var total = 0;
  for (final entity in resourceDir.listSync()) {
    if (entity is File) {
      try {
        total += entity.lengthSync();
      } catch (_) {}
    }
  }
  return total;
}

/// Approximate in-memory decoded cost of [payload] in bytes. Externalized images
/// contribute only their short `fulltext-resource://` URI, not image file bytes.
int fulltextMemoryCost(EbookFulltext payload) {
  var total = 0;
  for (final chapter in payload.chapters) {
    total += chapter.text.length;
    total += chapter.html?.length ?? 0;
    total += chapter.css?.length ?? 0;
  }
  return total;
}

/// Bounded LRU in-memory cache of decoded [EbookFulltext] payloads.
class FulltextMemoryCache {
  FulltextMemoryCache({
    this.maxEntries = kFulltextMemoryEntryLimit,
    this.maxBytes = kFulltextMemoryCostLimitBytes,
  });

  final int maxEntries;
  final int maxBytes;
  final Map<String, ({EbookFulltext payload, int cost})> _entries = {};
  int _totalBytes = 0;

  int get totalBytes => _totalBytes;
  int get length => _entries.length;

  EbookFulltext? get(String safeBookId) {
    final hit = _entries.remove(safeBookId);
    if (hit == null) return null;
    _entries[safeBookId] = hit;
    return hit.payload;
  }

  void put(String safeBookId, EbookFulltext payload) {
    remove(safeBookId);
    if (maxEntries <= 0 || maxBytes <= 0) return;
    final cost = fulltextMemoryCost(payload);
    if (cost > maxBytes) return;
    _entries[safeBookId] = (payload: payload, cost: cost);
    _totalBytes += cost;
    while (_entries.length > maxEntries || _totalBytes > maxBytes) {
      final oldestKey = _entries.keys.first;
      final removed = _entries.remove(oldestKey)!;
      _totalBytes -= removed.cost;
    }
  }

  void remove(String safeBookId) {
    final removed = _entries.remove(safeBookId);
    if (removed != null) _totalBytes -= removed.cost;
  }

  void clear() {
    _entries.clear();
    _totalBytes = 0;
  }
}
