/// Exact Unicode scalar position in one normalized source chapter.
class ReaderListeningPosition {
  const ReaderListeningPosition(this.chapterIndex, this.textOffset);
  final int chapterIndex;
  final int textOffset;

  /// A SentenceSpan coordinate: a Unicode scalar offset inside [source].
  factory ReaderListeningPosition.fromSourceScalar(int chapter, String source, int offset) {
    if (chapter < 0 || offset < 0 || offset >= source.runes.length) {
      throw const FormatException('Displayed anchor is outside source text');
    }
    return ReaderListeningPosition(chapter, offset);
  }

  factory ReaderListeningPosition.fromUtf16(int chapter, String source, int offset) {
    if (chapter < 0 || offset < 0 || offset >= source.length ||
        (offset > 0 && source.codeUnitAt(offset) >= 0xDC00 && source.codeUnitAt(offset) <= 0xDFFF)) {
      throw const FormatException('Reader position must identify a complete source character');
    }
    return ReaderListeningPosition(chapter, source.substring(0, offset).runes.length);
  }
}
