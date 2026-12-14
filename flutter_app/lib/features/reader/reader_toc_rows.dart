import '../../models/ebook_fulltext.dart';

/// One row of the reader's contents list (mirrors the 16e `ReaderTocRow`).
class ReaderTocRow {
  const ReaderTocRow({
    required this.title,
    required this.level,
    required this.chapterIndex,
    this.anchorOffset,
  });

  final String title;
  final int level;

  /// 0-based index into `EbookFulltext.chapters`; null when the entry has no parsed chapter.
  final int? chapterIndex;

  /// Scalar offset inside that chapter's text where the entry's fragment sits; null jumps to the chapter start.
  final int? anchorOffset;

  @override
  bool operator ==(Object other) =>
      other is ReaderTocRow &&
      other.title == title &&
      other.level == level &&
      other.chapterIndex == chapterIndex &&
      other.anchorOffset == anchorOffset;

  @override
  int get hashCode => Object.hash(title, level, chapterIndex, anchorOffset);

  @override
  String toString() =>
      'ReaderTocRow($title, $level, $chapterIndex, $anchorOffset)';
}

/// The book's nav indented by level, or its chapters when it has none (16e ReaderTocFlattener).
///
/// [names] holds the reader's chapter name overrides keyed by chapter index; they rename the
/// rows that open a chapter (a row pointing inside a chapter keeps the book's own title).
List<ReaderTocRow> readerTocRows(
  EbookFulltext fulltext, {
  Map<int, String> names = const {},
}) {
  if (fulltext.toc.isEmpty) {
    return [
      for (final (offset, chapter) in fulltext.chapters.indexed)
        ReaderTocRow(
          title: names[chapter.index] ?? chapter.displayTitle,
          level: 0,
          chapterIndex: offset,
        ),
    ];
  }
  final chapters = fulltext.chapters.length;
  List<ReaderTocRow> flatten(List<FulltextTocEntry> entries, int level) => [
    for (final entry in entries) ...[
      () {
        final index = switch (entry.chapterIndex) {
          final index? when index >= 1 && index <= chapters => index - 1,
          _ => null,
        };
        final fragment = entry.fragment;
        final renamed = index == null || fragment != null
            ? null
            : names[fulltext.chapters[index].index];
        return ReaderTocRow(
          title: renamed ?? entry.title,
          level: level,
          chapterIndex: index,
          anchorOffset: index == null || fragment == null
              ? null
              : fulltext.chapters[index].anchors?[fragment],
        );
      }(),
      ...flatten(entry.children, level + 1),
    ],
  ];
  return flatten(fulltext.toc, 0);
}

/// One row of a PDF's automatic contents list: the page the entry starts on (1-based).
class PdfContentsRow {
  const PdfContentsRow({
    required this.title,
    required this.level,
    required this.page,
  });

  final String title;
  final int level;
  final int page;

  @override
  bool operator ==(Object other) =>
      other is PdfContentsRow &&
      other.title == title &&
      other.level == level &&
      other.page == page;

  @override
  int get hashCode => Object.hash(title, level, page);
}

/// The contents list of a parsed PDF; empty when the book has no list (nothing to show).
/// A PDF chapter starts at `page-N`, so each entry opens the page its chapter starts on.
List<PdfContentsRow> pdfContentsRows(EbookFulltext fulltext) {
  if (fulltext.toc.isEmpty) return const [];
  return [
    for (final row in readerTocRows(fulltext))
      if (row.chapterIndex case final index?)
        if (_pdfPage(fulltext.chapters[index].sourcePath) case final page?)
          PdfContentsRow(title: row.title, level: row.level, page: page),
  ];
}

int? _pdfPage(String? sourcePath) {
  final page = int.tryParse(
    sourcePath?.startsWith('page-') ?? false ? sourcePath!.substring(5) : '',
  );
  return page != null && page >= 1 ? page : null;
}

/// The PDF contents list: from the cached parse when there is one, else from a parse of the
/// file itself (converter-core's outline, or its chapters/pages), which is then cached so the
/// list shows on open instead of only after the first listen. A failing parse is no list.
Future<List<PdfContentsRow>> loadPdfContents({
  required Future<EbookFulltext?> Function() readCached,
  required Future<EbookFulltext?> Function() parseAndCache,
}) async {
  final book = await readCached() ?? await parseAndCache();
  return book == null ? const [] : pdfContentsRows(book);
}
