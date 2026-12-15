import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:html/parser.dart' as html;

import '../conversion/converter_core_json.dart';
import '../library/storage/local_fulltext_resources.dart';

/// Adds presentation resources to Rust-owned chapter identities and text.
/// Never changes synthesis text, chapter indices or conversion behavior.
abstract final class EpubReaderResources {
  static Future<Map<String, dynamic>> enrich(
    Map<String, dynamic> metadata,
    String path, {
    Directory? cacheDirectory,
    String? bookId,
  }) {
    final cacheDirectoryPath = cacheDirectory?.path;
    return Isolate.run(
      () => enrichSync(
        metadata,
        path,
        cacheDirectory: cacheDirectoryPath == null
            ? null
            : Directory(cacheDirectoryPath),
        bookId: bookId,
      ),
    );
  }

  static Map<String, dynamic> enrichSync(
    Map<String, dynamic> metadata,
    String path, {
    Directory? cacheDirectory,
    String? bookId,
    Map<String, dynamic>? Function(String path)? readerBook,
  }) {
    metadata['bookTitle'] ??= metadata['title'];
    metadata['bookAuthor'] ??= metadata['author'];
    if (!path.toLowerCase().endsWith('.epub')) return metadata;
    final file = File(path);
    if (!file.existsSync() || file.lengthSync() > 64 * 1024 * 1024) {
      return metadata;
    }
    // Rust owns the projection (path resolution, CSS, images, limits); the archive walk below
    // only serves chapters Rust did not return, or a library without the symbol.
    final book = (readerBook ?? _sharedReaderBook)(path);
    final remaining = book == null
        ? null
        : _applyRustBook(
            metadata,
            book,
            cacheDirectory: cacheDirectory,
            safeBookId: bookId == null ? null : sanitizeFulltextBookId(bookId),
          );
    if (remaining != null && remaining == 0) return metadata;
    // Entries are read lazily from the file, so the archive is never held whole in memory,
    // and only the entries that are read are decompressed.
    final input = InputFileStream(path);
    try {
      return _enrichFrom(
        metadata,
        ZipDecoder().decodeStream(input),
        cacheDirectory: cacheDirectory,
        safeBookId: bookId == null ? null : sanitizeFulltextBookId(bookId),
      );
    } finally {
      input.closeSync();
    }
  }

  static Map<String, dynamic>? _sharedReaderBook(String path) {
    try {
      return ConverterCoreJson.sharedIfAvailable?.readerBook(path);
    } on Object {
      return null;
    }
  }

  /// Takes markup and CSS from Rust for every chapter whose `sourcePath` Rust also read, and
  /// returns how many chapters are left for the Dart fallback.
  static int _applyRustBook(
    Map<String, dynamic> metadata,
    Map<String, dynamic> book, {
    Directory? cacheDirectory,
    String? safeBookId,
  }) {
    final bySource = <String, Map>{
      for (final chapter in book['chapters'] as List? ?? const [])
        if (chapter is Map && chapter['sourcePath'] is String)
          chapter['sourcePath'] as String: chapter,
    };
    final pattern = RegExp(r'data:([\w.+/-]+);base64,([A-Za-z0-9+/=]+)');
    String spill(String value) {
      if (cacheDirectory == null || safeBookId == null) return value;
      return value.replaceAllMapped(pattern, (match) {
        final bytes = base64Decode(match[2]!);
        if (bytes.length <= kInlineResourceLimitBytes) return match[0]!;
        try {
          return writeContentAddressedResourceSync(
            cacheDirectory,
            safeBookId,
            bytes,
          );
        } catch (_) {
          return match[0]!;
        }
      });
    }

    var remaining = 0;
    for (final entry in metadata['chapters'] as List? ?? const []) {
      if (entry is! Map || entry['sourcePath'] is! String) continue;
      final rust = bySource[entry['sourcePath']];
      if (rust == null || rust['html'] is! String) {
        remaining++;
        continue;
      }
      entry['html'] = spill(rust['html'] as String);
      entry['css'] = spill((rust['css'] as String?) ?? '');
      entry['charCount'] = entry['textChars'];
    }
    return remaining;
  }

  static Map<String, dynamic> _enrichFrom(
    Map<String, dynamic> metadata,
    Archive archive, {
    Directory? cacheDirectory,
    String? safeBookId,
  }) {
    var budget = 128 * 1024 * 1024;
    List<int>? read(String name) {
      if (name.startsWith('/') || name.split('/').contains('..')) return null;
      final entry = archive.findFile(name);
      if (entry == null ||
          !entry.isFile ||
          entry.size > 32 * 1024 * 1024 ||
          entry.size > budget) {
        return null;
      }
      budget -= entry.size;
      return entry.content;
    }

    String? resolve(String from, String reference) {
      final uri = Uri.tryParse(reference);
      if (uri == null || uri.hasScheme || reference.startsWith('//')) {
        return null;
      }
      // The href is a URL; ZIP entry names are not percent-encoded.
      try {
        return Uri(path: from).resolveUri(uri).pathSegments.join('/');
      } on FormatException {
        return null;
      }
    }

    String? resource(String from, String reference) {
      final target = resolve(from, reference);
      final bytes = target == null ? null : read(target);
      if (bytes == null) return null;
      if (cacheDirectory != null &&
          safeBookId != null &&
          bytes.length > kInlineResourceLimitBytes) {
        try {
          return writeContentAddressedResourceSync(
            cacheDirectory,
            safeBookId,
            bytes,
          );
        } catch (_) {
          // Fall back to inline data URI if the cache file cannot be written.
        }
      }
      final mime = switch (target!.split('.').last.toLowerCase()) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'gif' => 'image/gif',
        'svg' => 'image/svg+xml',
        'ttf' => 'font/ttf',
        'otf' => 'font/otf',
        'woff' => 'font/woff',
        _ => 'application/octet-stream',
      };
      return 'data:$mime;base64,${base64Encode(bytes)}';
    }

    for (final entry in metadata['chapters'] as List? ?? const []) {
      if (entry is! Map || entry['sourcePath'] is! String) continue;
      final source = entry['sourcePath'] as String;
      final bytes = read(source);
      if (bytes == null) continue;
      final document = html.parse(utf8.decode(bytes, allowMalformed: true));
      final css = <String>[];
      for (final link in document.querySelectorAll('link[rel="stylesheet"]')) {
        final target = resolve(source, link.attributes['href'] ?? '');
        final stylesheet = target == null ? null : read(target);
        if (stylesheet == null) continue;
        final styles = utf8
            .decode(stylesheet, allowMalformed: true)
            .replaceAllMapped(
              RegExp(r'''url\(\s*["']?([^\s)"']+)["']?\s*\)'''),
              (match) => 'url("${resource(target!, match[1]!) ?? match[1]}")',
            );
        css.add(styles);
      }
      css.addAll(
        document.querySelectorAll('style').map((element) => element.text),
      );
      for (final image in document.querySelectorAll('img[src]')) {
        final original = image.attributes['src']!;
        final embedded = resource(source, original);
        if (embedded != null) image.attributes['src'] = embedded;
      }
      // SVG cover pages reference their picture as <image xlink:href> or <image href>.
      for (final image in document.querySelectorAll('image')) {
        // Foreign attributes such as xlink:href use a non-String key in package:html.
        for (final name in image.attributes.keys.toList()) {
          if (!name.toString().endsWith('href')) continue;
          final embedded = resource(source, image.attributes[name]!);
          if (embedded != null) image.attributes[name] = embedded;
        }
      }
      // Cross-document links retain their href for the reader's link resolver.
      // Embedded scripts and remote resources never execute in flutter_html.
      entry['html'] = document.outerHtml;
      entry['css'] = css.join('\n');
      entry['charCount'] = entry['textChars'];
    }
    return metadata;
  }
}
