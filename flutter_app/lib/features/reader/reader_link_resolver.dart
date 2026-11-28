import '../../models/ebook_fulltext.dart';

/// Where a tapped link in a chapter leads.
sealed class ReaderLinkDestination {
  const ReaderLinkDestination();
}

/// Another chapter (by its position in the book) and an optional anchor.
class ReaderLinkChapter extends ReaderLinkDestination {
  const ReaderLinkChapter(this.position, {this.fragment});

  final int position;
  final String? fragment;

  @override
  bool operator ==(Object other) =>
      other is ReaderLinkChapter &&
      other.position == position &&
      other.fragment == fragment;

  @override
  int get hashCode => Object.hash(position, fragment);

  @override
  String toString() => 'ReaderLinkChapter($position, fragment: $fragment)';
}

/// A web, mail or phone link that opens outside the reader.
class ReaderLinkExternal extends ReaderLinkDestination {
  const ReaderLinkExternal(this.uri);

  final Uri uri;
}

/// A link whose target is not part of the book.
class ReaderLinkUnresolved extends ReaderLinkDestination {
  const ReaderLinkUnresolved();
}

/// Mirrors the 16e `ReaderLinkResolver`.
class ReaderLinkResolver {
  const ReaderLinkResolver._();

  static const _external = {'http', 'https', 'mailto', 'tel'};

  static ReaderLinkDestination destination(
    String? href, {
    required FulltextChapter currentChapter,
    required List<FulltextChapter> chapters,
  }) {
    final raw = href?.trim() ?? '';
    if (raw.isEmpty) return const ReaderLinkUnresolved();
    final uri = Uri.tryParse(raw);
    if (uri != null && _external.contains(uri.scheme.toLowerCase())) {
      return ReaderLinkExternal(uri);
    }
    final hash = raw.indexOf('#');
    final path = hash < 0 ? raw : raw.substring(0, hash);
    final fragment = hash < 0 || hash == raw.length - 1
        ? null
        : Uri.decodeComponent(raw.substring(hash + 1));
    final here = chapters.indexWhere((c) => c.index == currentChapter.index);
    if (path.isEmpty) {
      if (fragment == null || here < 0) return const ReaderLinkUnresolved();
      return ReaderLinkChapter(here, fragment: fragment);
    }
    final base = currentChapter.sourcePath;
    final target = _normalize(
      base == null || path.startsWith('/')
          ? path
          : '${base.contains('/') ? base.substring(0, base.lastIndexOf('/') + 1) : ''}$path',
    );
    var decoded = target;
    try {
      decoded = Uri.decodeFull(target);
    } on FormatException {
      // keep the raw path
    }
    for (var i = 0; i < chapters.length; i++) {
      final p = chapters[i].sourcePath;
      if (p == null) continue;
      final n = _normalize(p);
      if (n == target || n == decoded || n.endsWith('/$decoded')) {
        return ReaderLinkChapter(i, fragment: fragment);
      }
    }
    return const ReaderLinkUnresolved();
  }

  static String _normalize(String path) {
    final out = <String>[];
    for (final part in path.replaceAll('\\', '/').split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (out.isNotEmpty) out.removeLast();
        continue;
      }
      out.add(part);
    }
    return out.join('/');
  }
}
