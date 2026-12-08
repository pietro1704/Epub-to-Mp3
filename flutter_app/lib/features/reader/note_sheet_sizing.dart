import '../../models/ebook_fulltext.dart';

/// The note sheet never exceeds this share of the screen; a longer note scrolls inside it.
/// Mirrors the 16e `ReaderNoteSheetSizing.maxHeightFraction`.
const double kNoteSheetMaxFraction = 0.6;

double noteSheetMaxHeight(double screenHeight) =>
    screenHeight * kNoteSheetMaxFraction;

/// The reader is already at an in-chapter reference, so only a note elsewhere offers the jump.
bool noteShowsJump({
  required int originPosition,
  required int targetPosition,
}) => originPosition != targetPosition;

const int _chapterPreviewRunes = 400;
const int _notePreviewRunes = 6000;

/// The note under [offset]: up to the next anchor of the chapter, so the whole note is
/// reachable. With no offset (a chapter-level link) it is the opening of the chapter.
String notePreviewText(FulltextChapter target, int? offset) {
  final runes = target.text.runes.toList();
  if (offset == null) {
    return String.fromCharCodes(runes.take(_chapterPreviewRunes));
  }
  final from = offset.clamp(0, runes.length);
  int? next;
  for (final o in target.anchors?.values ?? const <int>[]) {
    if (o > from && (next == null || o < next)) next = o;
  }
  final to = (next ?? runes.length).clamp(from, runes.length);
  return String.fromCharCodes(
    runes.skip(from).take((to - from).clamp(0, _notePreviewRunes)),
  ).trim();
}
