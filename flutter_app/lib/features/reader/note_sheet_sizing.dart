import '../../models/ebook_fulltext.dart';

/// The note sheet never exceeds this share of the screen; a longer note scrolls inside it.
/// Mirrors the 16e `ReaderNoteSheetSizing.maxHeightFraction`.
const double kNoteSheetMaxFraction = 0.6;

double noteSheetMaxHeight(double screenHeight) =>
    screenHeight * kNoteSheetMaxFraction;

/// A note opened from its own chapter needs no jump; a note elsewhere and a same-chapter
/// cross-reference that is not a note keep "Go to position".
bool noteShowsJump({
  required int originPosition,
  required int targetPosition,
  required bool targetIsNote,
}) => originPosition != targetPosition || !targetIsNote;

/// Whether [href] (as tapped in [origin]) leads to a note, as decided by the Rust parser.
bool linkLeadsToNote(FulltextChapter origin, String? href) {
  final links = origin.noteLinks;
  if (links == null || href == null) return false;
  var key = href.trim();
  try {
    key = Uri.decodeFull(key);
  } on ArgumentError {
    // Keep the raw text: a malformed escape can still equal a stored href.
  }
  return links.contains(key);
}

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
