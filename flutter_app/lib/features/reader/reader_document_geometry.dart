import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/rendering.dart';

/// Geometry measured from the actual rich text, including inline resources.
/// Source positions are UTF-16 offsets into the unmodified chapter text.
class ReaderDocumentGeometry {
  ReaderDocumentGeometry(
    this.height,
    this.fragments,
    this.paragraphs, [
    this.segments = const [],
  ]);

  final double height;
  final List<Rect> fragments;
  final List<MappedReaderParagraph> paragraphs;

  /// Every rendered paragraph in reading order with where its text starts in
  /// the document's selectable content (the axis of a selection range).
  final List<ReaderContentSegment> segments;

  static final _listMarker = RegExp(
    r'^(?:(?:\d+|[a-zA-Z]|[ivxlcdm]+|[IVXLCDM]+)\.|[•◦▪▫■□‣])$',
  );

  static ReaderDocumentGeometry measure(RenderBox content, String source) {
    final fragments = <Rect>[];
    final paragraphs = <MappedReaderParagraph>[];
    final segments = <ReaderContentSegment>[];
    final normalized = NormalizedReaderText(source);
    var cursor = 0;
    var contentCursor = 0;
    void visit(RenderObject object) {
      if (object is RenderParagraph && object.hasSize) {
        final text = object.text.toPlainText(includeSemanticsLabels: false);
        // A selection range counts the text of the document, not the widget
        // placeholders of wrapper paragraphs that hold nothing else.
        if (text.replaceAll('\uFFFC', '').isNotEmpty) {
          segments.add(
            ReaderContentSegment(object, contentCursor, text.length),
          );
          contentCursor += text.length;
        }
        // A scaled system font nests paragraphs under a scale transform, so the
        // whole box has to be transformed, not only its origin.
        final toContent = object.getTransformTo(content);
        var textOffset = 0;
        void protect(InlineSpan span) {
          if (span is TextSpan) {
            final length = span.text?.length ?? 0;
            // Blank lines hold nothing to clip, and never earn a page after a picture.
            if (length > 0 && span.text!.trim().isNotEmpty) {
              fragments.addAll(
                object
                    .getBoxesForSelection(
                      TextSelection(
                        baseOffset: textOffset,
                        extentOffset: textOffset + length,
                      ),
                      boxHeightStyle: BoxHeightStyle.max,
                    )
                    .map(
                      (box) =>
                          MatrixUtils.transformRect(toContent, box.toRect()),
                    ),
              );
            }
            textOffset += length;
            for (final child in span.children ?? const <InlineSpan>[]) {
              protect(child);
            }
          } else if (span is PlaceholderSpan) {
            textOffset++;
          }
        }

        protect(object.text);
        final rendered = NormalizedReaderText(text);
        // A list marker is drawn, not narrated: matching one against a number in the
        // text would carry the cursor past the paragraphs in between.
        final match =
            rendered.text.isEmpty ||
                text.contains('\uFFFC') ||
                _listMarker.hasMatch(rendered.text)
            ? -1
            : normalized.text.indexOf(rendered.text, cursor);
        if (match >= 0) {
          paragraphs.add(
            MappedReaderParagraph(
              object,
              toContent,
              rendered,
              normalized,
              match,
            ),
          );
          cursor = match + rendered.text.length;
        }
      } else if (object is RenderImage && object.hasSize) {
        fragments.add(
          MatrixUtils.transformRect(
            object.getTransformTo(content),
            Offset.zero & object.size,
          ),
        );
      }
      object.visitChildren(visit);
    }

    visit(content);
    fragments.sort((a, b) => a.top.compareTo(b.top));
    return ReaderDocumentGeometry(
      content.size.height,
      fragments,
      paragraphs,
      segments,
    );
  }

  double? _pagedViewport;
  List<double> _pagedOffsets = const [0];

  /// Boundaries for page turns and source anchor restoration. The surface asks on
  /// every build and scroll tick while the geometry never changes, so the last
  /// viewport's answer is kept.
  List<double> pageOffsets(double viewport) {
    if (_pagedViewport != viewport) {
      _pagedOffsets = List.unmodifiable(_computePageOffsets(viewport));
      _pagedViewport = viewport;
    }
    return _pagedOffsets;
  }

  List<double> _computePageOffsets(double viewport) {
    if (viewport <= 0) return const [0];
    final offsets = <double>[0];
    // The document padding is not content: a page that would hold only it stays out.
    final contentEnd = fragments.isEmpty
        ? height
        : fragments.map((fragment) => fragment.bottom).reduce(math.max);
    while (offsets.last + viewport < contentEnd - 0.5) {
      final start = offsets.last;
      var end = start + viewport;
      for (final fragment in fragments) {
        if (fragment.top < end - 0.5 && fragment.bottom > end + 0.5) {
          if (fragment.height > viewport) return const [];
          end = fragment.top;
        }
      }
      if (end <= start + 0.5) return const [];
      // Nothing to show before the break (a blank line above a picture): the page
      // starts at the break instead of turning into an empty page.
      if (!fragments.any((f) => f.bottom > start + 0.5 && f.top < end - 0.5)) {
        offsets[offsets.length - 1] = end;
        continue;
      }
      offsets.add(end);
    }
    return offsets;
  }

  /// Source UTF-16 offset of a selection offset counted over the selectable
  /// content of the whole document. A position inside a paragraph that cannot
  /// be mapped (it holds inline images) moves to the next one that can.
  int? sourceOffsetForContentOffset(int contentOffset) {
    var offset = contentOffset;
    for (final segment in segments) {
      if (offset >= segment.start + segment.length) continue;
      final mapped = paragraphs
          .where((paragraph) => identical(paragraph.render, segment.render))
          .firstOrNull;
      if (mapped != null) {
        return mapped.sourceOffsetForLocal(
          (offset - segment.start).clamp(0, segment.length),
        );
      }
      offset = segment.start + segment.length;
    }
    return null;
  }

  /// Where "Play from here" starts for a selection at [contentOffset], in
  /// source UTF-16. The shown text decides, as in converter-core's listening
  /// anchor: a paragraph that cannot be mapped must not move or lose the start.
  int? playbackOffsetForContentOffset(int contentOffset, String source) {
    final mapped = sourceOffsetForContentOffset(contentOffset);
    final shown = <String>[];
    for (final segment in segments) {
      if (contentOffset >= segment.start + segment.length) continue;
      final text = segment.render.text.toPlainText(
        includeSemanticsLabels: false,
      );
      if (_listMarker.hasMatch(text.trim())) continue;
      shown.add(
        text.substring((contentOffset - segment.start).clamp(0, text.length)),
      );
      if (shown.join(' ').runes.length >= _anchorLength) break;
    }
    if (shown.isEmpty) return mapped;
    final near = mapped ?? source.length;
    // The following blocks may differ from the source: the touched one alone
    // is the second try.
    for (final text in [shown.join(' '), shown.first]) {
      final found = anchoredSourceOffset(
        source,
        String.fromCharCodes(text.runes.take(_anchorLength)),
        near,
      );
      if (found != null) return found;
    }
    return mapped;
  }

  static const _anchorLength = 48;

  /// Whether the text was laid out again since the measurement (flutter_html rebuilds
  /// its paragraphs when, say, an image above them decodes): the boxes are gone.
  bool get detached => paragraphs.any((paragraph) => !paragraph.render.attached);

  int? sourceOffsetAt(double top) {
    for (final paragraph in paragraphs) {
      if (!paragraph.render.attached || !paragraph.render.hasSize) continue;
      final bounds = paragraph.bounds;
      if (bounds.bottom <= top) continue;
      final height = paragraph.render.size.height;
      final scale = bounds.height > 0 ? height / bounds.height : 1.0;
      return paragraph.sourceOffsetAt(
        Offset(0, ((top - bounds.top) * scale).clamp(0, height)),
      );
    }
    return null;
  }

  /// Test seam: how many times boxes were computed (the perf test counts work per scroll).
  @visibleForTesting
  static int debugBoxesForCalls = 0;

  List<Rect> boxesFor(TextRange sourceRange) {
    debugBoxesForCalls++;
    return [
      for (final paragraph in paragraphs) ...paragraph.boxesFor(sourceRange),
    ];
  }

  /// Glyph tops (ascenders, parentheses) can pass the edge of their line box by about a
  /// pixel; the guards hide that too. Less than the leading between lines, so the
  /// descenders of the last whole line are never touched.
  static const inkOverflow = 2.0;

  /// Cover only the fragments intersecting viewport edges, not whole lines.
  (double, double) edgeGuards(double offset, double viewport) {
    var top = 0.0;
    var bottom = 0.0;
    for (final fragment in fragments) {
      if (fragment.height > viewport) continue;
      if (fragment.top < offset - 0.5 && fragment.bottom > offset + 0.5) {
        top = (fragment.bottom + inkOverflow - offset).clamp(top, viewport);
      }
      if (fragment.top < offset + viewport - 0.5 &&
          fragment.bottom > offset + viewport + 0.5) {
        bottom = (offset + viewport - fragment.top + inkOverflow).clamp(
          bottom,
          viewport,
        );
      }
    }
    return (top, bottom);
  }
}

final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// UTF-16 offset of the occurrence of [anchor] in [source] closest to [near].
/// Only letters and digits are compared, like converter-core: whitespace,
/// punctuation and soft hyphens differ between the shown and the source text.
int? anchoredSourceOffset(String source, String anchor, int near) {
  final wanted = _letterOrDigit.allMatches(anchor).map((m) => m[0]).join();
  if (wanted.isEmpty) return null;
  final letters = StringBuffer();
  final offsets = <int, int>{};
  for (final match in _letterOrDigit.allMatches(source)) {
    offsets[letters.length] = match.start;
    letters.write(match[0]);
  }
  final haystack = letters.toString();
  int? best;
  for (
    var at = haystack.indexOf(wanted);
    at >= 0;
    at = haystack.indexOf(wanted, at + 1)
  ) {
    final offset = offsets[at];
    if (offset == null) continue;
    if (best == null || (offset - near).abs() < (best - near).abs()) {
      best = offset;
    }
  }
  return best;
}

/// One rendered paragraph's slice of the document's selectable content.
class ReaderContentSegment {
  const ReaderContentSegment(this.render, this.start, this.length);
  final RenderParagraph render;
  final int start;
  final int length;
}

/// The UTF-16 units matched by the regular expression `\s`, without building an
/// expression and a string for every unit of a whole chapter.
bool _isWhitespaceUnit(int unit) =>
    unit >= 0x09 && unit <= 0x0d ||
    unit == 0x20 ||
    unit == 0xa0 ||
    unit == 0x1680 ||
    unit >= 0x2000 && unit <= 0x200a ||
    unit == 0x2028 ||
    unit == 0x2029 ||
    unit == 0x202f ||
    unit == 0x205f ||
    unit == 0x3000 ||
    unit == 0xfeff;

/// Whitespace normalization retains a reversible mapping to source UTF-16.
class NormalizedReaderText {
  NormalizedReaderText(String source) {
    final output = StringBuffer();
    var whitespace = false;
    for (var i = 0; i < source.length; i++) {
      final unit = source.codeUnitAt(i);
      if (_isWhitespaceUnit(unit)) {
        if (output.isNotEmpty && !whitespace) {
          output.write(' ');
          offsets.add(i);
          whitespace = true;
        }
      } else {
        output.writeCharCode(unit);
        offsets.add(i);
        whitespace = false;
      }
    }
    text = output.toString().trimRight();
    if (offsets.length > text.length) offsets.removeLast();
    offsets.add(source.length);
  }
  late final String text;
  final List<int> offsets = [];
}

class MappedReaderParagraph {
  MappedReaderParagraph(
    this.render,
    this.toContent,
    this.rendered,
    this.source,
    this.start,
  );
  final RenderParagraph render;

  /// From the paragraph's own coordinates to the document's.
  final Matrix4 toContent;
  Rect get bounds =>
      MatrixUtils.transformRect(toContent, Offset.zero & render.size);
  final NormalizedReaderText rendered;
  final NormalizedReaderText source;
  final int start;

  int sourceOffsetAt(Offset position) =>
      sourceOffsetForLocal(render.getPositionForOffset(position).offset);

  /// [local] is an index into this paragraph's own plain text.
  int sourceOffsetForLocal(int local) {
    var normalized = _indexAtOrAfter(rendered.offsets, local);
    if (normalized < 0) normalized = rendered.text.length;
    return source.offsets[(start + normalized).clamp(0, source.text.length)];
  }

  List<Rect> boxesFor(TextRange range) {
    if (!render.attached || !render.hasSize) return const [];
    // Binary searches: every paragraph of a long chapter asks this.
    final first = _indexAtOrAfter(source.offsets, range.start);
    final last = _indexAtOrAfter(source.offsets, range.end);
    if (first < 0 ||
        last < 0 ||
        last <= start ||
        first >= start + rendered.text.length) {
      return const [];
    }
    final localStart =
        rendered.offsets[(first - start).clamp(0, rendered.text.length)];
    final localEnd =
        rendered.offsets[(last - start).clamp(0, rendered.text.length)];
    return render
        .getBoxesForSelection(
          TextSelection(baseOffset: localStart, extentOffset: localEnd),
        )
        .map((box) => MatrixUtils.transformRect(toContent, box.toRect()))
        .toList();
  }
}

/// The first index of the ascending [offsets] holding [value] or more, or -1.
int _indexAtOrAfter(List<int> offsets, int value) {
  var low = 0;
  var high = offsets.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    if (offsets[middle] < value) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low == offsets.length ? -1 : low;
}
