import 'package:freezed_annotation/freezed_annotation.dart';
import '../services/conversion/converter_core_json.dart';
import 'fallback_chapter_name.dart';

part 'ebook_fulltext.freezed.dart';
part 'ebook_fulltext.g.dart';

/// Sentence span of a chapter, split by converter-core (`sentence_spans`).
/// [startChar]/[endChar] are Unicode scalar offsets in the chapter's own text.
/// Used by SyncEngine for highlight + ReaderView for rendering.
@freezed
abstract class SentenceSpan with _$SentenceSpan {
  const factory SentenceSpan({
    required String id,
    required String text,
    required int startChar,
    required int endChar,
  }) = _SentenceSpan;
}

@freezed
abstract class FulltextSegment with _$FulltextSegment {
  const factory FulltextSegment({
    String? id,
    required String text,
    int? startMs,
    int? endMs,
  }) = _FulltextSegment;

  factory FulltextSegment.fromJson(Map<String, dynamic> json) =>
      _$FulltextSegmentFromJson(json);
}

/// One footnote body of a chapter, as extracted by the shared Rust parser.
@freezed
abstract class FulltextFootnote with _$FulltextFootnote {
  const factory FulltextFootnote({String? number, required String text}) =
      _FulltextFootnote;

  factory FulltextFootnote.fromJson(Map<String, dynamic> json) =>
      _$FulltextFootnoteFromJson(json);
}

int _flexInt(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

@freezed
abstract class FulltextChapter with _$FulltextChapter {
  const FulltextChapter._();
  const factory FulltextChapter({
    @JsonKey(fromJson: _flexInt) required int index,
    String? name,
    required String text,
    String? html,
    String? css,
    int? charCount,
    List<FulltextSegment>? segments,
    List<FulltextFootnote>? footnotes,

    /// Hrefs of this chapter's links that lead to a footnote/endnote, decided by the Rust parser.
    List<String>? noteLinks,

    /// TOC fragment id -> scalar offset inside [text]; absent when the book has none.
    Map<String, int>? anchors,

    /// Where the chapter starts in the source: an EPUB file path, or `page-N` for a PDF.
    String? sourcePath,
  }) = _FulltextChapter;

  factory FulltextChapter.fromJson(Map<String, dynamic> json) =>
      _$FulltextChapterFromJson(json);

  /// Whether the chapter carries notes; the Footnotes panel says so when it does not.
  bool get hasFootnotes => footnotes?.isNotEmpty ?? false;

  String get displayTitle {
    final candidate = name?.trim();
    if (candidate == null || candidate.isEmpty || _looksLikeMimeType(candidate)) {
      return FallbackChapterName.of(index);
    }
    return FallbackChapterName.localizedGenerated(candidate) ?? candidate;
  }

  static bool _looksLikeMimeType(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized.startsWith('application/') ||
        normalized.startsWith('text/') ||
        normalized.startsWith('image/') ||
        normalized.startsWith('audio/') ||
        normalized.startsWith('video/');
  }

  /// Counts the splits converter-core actually ran, so a test can prove a rebuild
  /// does not repeat the work.
  @visibleForTesting
  static int splitSentencesCalls = 0;

  /// This chapter's sentences as converter-core splits them; empty when the converter
  /// library is unavailable. Kept per chapter instance and library.
  List<SentenceSpan> splitSentences() {
    final core = ConverterCoreJson.sharedIfAvailable;
    if (core == null) return const [];
    final cached = _sentenceSpans[this];
    if (cached != null && identical(cached.$1, core)) return cached.$2;
    splitSentencesCalls++;
    final response = core.sentenceTiming({'chapterIndex': index, 'text': text});
    final spans = List<SentenceSpan>.unmodifiable(
      sentenceSpansFromJson(response?['spans']),
    );
    if (response != null) _sentenceSpans[this] = (core, spans);
    return spans;
  }
}

final _sentenceSpans = Expando<(ConverterCoreJson, List<SentenceSpan>)>('sentenceSpans');

/// The `spans` of a converter-core sentence timing response.
List<SentenceSpan> sentenceSpansFromJson(Object? spans) => [
  for (final span in (spans as List? ?? const []).cast<Map>())
    SentenceSpan(
      id: span['id'] as String,
      text: span['text'] as String,
      startChar: span['startChar'] as int,
      endChar: span['endChar'] as int,
    ),
];

/// One nav/NCX entry; [chapterIndex] is the 1-based position in `chapters`.
@freezed
abstract class FulltextTocEntry with _$FulltextTocEntry {
  const factory FulltextTocEntry({
    required String title,
    @Default(1) int level,
    int? chapterIndex,

    /// The `#fragment` the entry points at inside its chapter's file, when it has one.
    String? fragment,
    @Default(<FulltextTocEntry>[]) List<FulltextTocEntry> children,
  }) = _FulltextTocEntry;

  factory FulltextTocEntry.fromJson(Map<String, dynamic> json) =>
      _$FulltextTocEntryFromJson(json);
}

@freezed
abstract class EbookFulltext with _$EbookFulltext {
  const factory EbookFulltext({
    required String jobId,
    String? bookTitle,
    String? bookAuthor,
    required List<FulltextChapter> chapters,

    /// The book's own contents list (nav/NCX); empty when the book has none.
    @Default(<FulltextTocEntry>[]) List<FulltextTocEntry> toc,

    /// PDF pages without selectable text that the shared parser left out; 0 for EPUBs.
    @Default(0) @JsonKey(name: 'skipped_pages') int skippedPages,
  }) = _EbookFulltext;

  factory EbookFulltext.fromJson(Map<String, dynamic> json) =>
      _$EbookFulltextFromJson(json);
}
