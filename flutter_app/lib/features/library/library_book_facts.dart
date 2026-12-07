import '../../models/book_entity.dart';
import '../../models/ebook_fulltext.dart';
import '../../services/conversion/local_conversion_record.dart';

enum LibraryAudioState { notConverted, partial, complete }

/// What a library card says about a book, derived only from data the app already keeps:
/// the library entry, the cached text, the latest local conversion job and the resume position.
class LibraryBookFacts {
  const LibraryBookFacts({
    required this.format,
    required this.isPdf,
    this.chapterCount,
    this.resumeChapter,
    this.audioState = LibraryAudioState.notConverted,
    this.audioDone = 0,
    this.audioTotal = 0,
    this.addedAt,
    this.lastReadAt,
    this.pageCount,
    this.pdfPage,
    this.languageCode,
    this.audioSeconds,
  });

  /// `PDF` or `EPUB`.
  final String format;
  final bool isPdf;

  /// Chapters of the parsed text; for a PDF these are not its pages.
  final int? chapterCount;

  /// Pages of a PDF file; null when it could not be read.
  final int? pageCount;

  /// 1-based PDF page the reader last showed.
  final int? pdfPage;

  /// Main language of the book, from Rust's analysis or the user's correction.
  final String? languageCode;

  /// Length of the finished audio; null unless every finished chapter was measured.
  final double? audioSeconds;

  /// 1-based chapter the reader last stopped in.
  final int? resumeChapter;
  final LibraryAudioState audioState;
  final int audioDone;
  final int audioTotal;
  /// Both dates are shown, like the 16e: when the book was added and when it was last read.
  final DateTime? addedAt;
  final DateTime? lastReadAt;

  /// How many pages (PDF) or chapters the book has, when known.
  int? get unitCount => isPdf ? pageCount : chapterCount;

  /// 1-based page (PDF) or chapter the reader is at.
  int? get position => isPdf ? pdfPage : resumeChapter;

  /// Share of the book read, 0-100: pages up to the saved one for a PDF, otherwise
  /// chapters finished before the current one.
  int? get progressPercent {
    final total = unitCount;
    final current = position;
    if (total == null || total <= 0 || current == null || current > total) {
      return null;
    }
    final read = isPdf ? current : current - 1;
    return ((read * 100) / total).round().clamp(0, 100);
  }

  static LibraryBookFacts of(
    BookEntity book, {
    EbookFulltext? fulltext,
    LocalConversionJob? job,
    ({int chapter, double seconds})? resume,
    int? pageCount,
    int? pdfPage,
    String? languageCode,
    double? audioSeconds,
    DateTime? lastReadAt,
  }) {
    final isPdf = book.filePath.toLowerCase().endsWith('.pdf');
    final chapters = job?.chapters ?? const <LocalConversionChapter>[];
    final done = chapters.where((c) => c.status == 'completed').length;
    final state = chapters.isEmpty || done == 0
        ? LibraryAudioState.notConverted
        : done == chapters.length
        ? LibraryAudioState.complete
        : LibraryAudioState.partial;
    return LibraryBookFacts(
      format: isPdf ? 'PDF' : 'EPUB',
      isPdf: isPdf,
      chapterCount: fulltext?.chapters.length,
      resumeChapter: resume == null ? null : resume.chapter + 1,
      audioState: state,
      audioDone: done,
      audioTotal: chapters.length,
      pageCount: pageCount,
      pdfPage: pdfPage,
      languageCode: languageCode,
      audioSeconds: audioSeconds,
      addedAt: book.addedAt,
      lastReadAt: lastReadAt,
    );
  }
}
