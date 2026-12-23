import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectionStatus;
import 'package:flutter_html/flutter_html.dart';

import '../../l10n/app_localizations.dart';
import '../../models/app_settings.dart';
import '../../models/ebook_fulltext.dart';
import '../library/storage/local_fulltext_cache.dart';
import '../library/storage/local_fulltext_resources.dart';
import 'page_image_bytes.dart';
import 'reader_html_styles.dart';
import 'reader_typography.dart';
import 'scalar_utf16_index.dart';

export 'reader_html_styles.dart' hide readerBookRules, readerIndentTag;

/// Link colour that meets WCAG AA (4.5:1) on [background] (Apple #1501): the system
/// link blue keeps its hue and is darkened or lightened only until it passes.
Color readerLinkColor(Color background) {
  final dark = background.computeLuminance() < 0.18;
  final base = HSLColor.fromColor(
    dark ? const Color(0xff0a84ff) : const Color(0xff007aff),
  );
  double ratio(Color c) {
    final a = c.computeLuminance(), b = background.computeLuminance();
    return ((a > b ? a : b) + 0.05) / ((a > b ? b : a) + 0.05);
  }

  if (ratio(base.toColor()) >= 4.5) return base.toColor();
  for (final lighten in dark ? [true, false] : [false, true]) {
    for (var step = 1; step <= 100; step++) {
      final l = lighten
          ? base.lightness + (1 - base.lightness) * step / 100
          : base.lightness * (1 - step / 100);
      final candidate = base.withLightness(l.clamp(0.0, 1.0)).toColor();
      if (ratio(candidate) >= 4.5) return candidate;
    }
  }
  return dark ? Colors.white : Colors.black;
}

class ReaderHtmlChapterContent extends StatelessWidget {
  const ReaderHtmlChapterContent({
    super.key,
    required this.html,
    this.css,
    this.onLinkTap,
    required this.settings,
    required this.bg,
    required this.fg,
    required this.bodyStyle,
    required this.headingStyle,
    this.maxImageHeight,
    this.resolveResourceFile,
  });

  final String html;
  final String? css;
  final ValueChanged<String?>? onLinkTap;
  final MirrorAppSettings settings;
  final Color bg, fg;
  final TextStyle bodyStyle, headingStyle;

  /// Usable page height in paginated layout: taller images scale down to it.
  final double? maxImageHeight;

  /// Resolves externalized `fulltext-resource://` image URIs to files on disk.
  final File? Function(String uri)? resolveResourceFile;

  /// Shared rich content for scrolling and measured pagination. Explicit
  /// reader choices override source CSS; otherwise its typography survives.
  @override
  Widget build(BuildContext context) {
    final bodyFontSize = bodyStyle.fontSize ?? 18.0;
    final headingCap = cappedHeadingSize(bodyFontSize);
    final textAlign = flutterTextAlign(settings.readerTextAlignment);
    final bodyStyleHtml = Style(
      fontSize: settings.readerOverrideFontSize ? FontSize(bodyFontSize) : null,
      fontFamily: settings.readerOverrideFontFamily
          ? bodyStyle.fontFamily
          : null,
      lineHeight: settings.readerOverrideLineSpacing
          ? LineHeight(bodyStyle.height ?? 1.5)
          : null,
      textAlign: settings.readerOverrideAlignment ? textAlign : null,
      backgroundColor: bg,
    );
    final headingStyleHtml = Style(
      fontSize: settings.readerOverrideFontSize ? FontSize(headingCap) : null,
      fontFamily: settings.readerOverrideFontFamily
          ? headingStyle.fontFamily
          : null,
    );
    final rawCss = css == null
        ? null
        : withoutPercentHeights(css!.replaceFirst('\uFEFF', ''));
    final smallCapsHtml = withTextIndent(
      withSmallCaps(html, rawCss),
      rawCss,
      bodyFontSize,
    );
    final (pageHtml, bookCss) = rawCss == null
        ? (smallCapsHtml, null)
        : readerBookRules(smallCapsHtml, rawCss);
    final sourceStyles = bookCss == null
        ? <String, Style>{}
        : rulesInUse(Style.fromCss(bookCss, null), pageHtml);
    // iPhone reference: the publisher's colours are kept only in the Light theme; any other
    // theme paints its own foreground (EpubFontPresentation.applyThemeAndOverrides).
    final keepsBookColours = settings.readerTheme == ReaderTheme.light;
    Style themed(String selector, Style base) {
      final source = sourceStyles[selector] ?? Style();
      final bookColour = keepsBookColours ? source.color : null;
      return source.merge(base).copyWith(color: bookColour ?? fg);
    }

    return Html(
      // The rules go once, in `style`: a `<style>` block would apply them all again.
      data: svgPicturesAsImages(tablesAsBlocks(pageHtml)),
      // Not onLinkTap: flutter_html then keeps `#id` links and scrolls by itself,
      // past the page boundaries and the link preview.
      onAnchorTap: (url, _, _) => onLinkTap?.call(url),
      extensions: [
        TagExtension.inline(
          tagsToExtend: {readerIndentTag},
          // Characters of almost no size: their letter spacing is the indent.
          builder: (context) =>
              readerIndentRun(double.parse(context.attributes['width']!)),
        ),
        // flutter_html converts `em` only for elements with children, so the empty `hr` kept
        // its em margins and CssBoxWidget scaled them again on every layout (a page-high gap).
        TagExtension(
          tagsToExtend: {'hr'},
          builder: (context) => _horizontalRule(context.style!, fg),
        ),
        TagExtension(
          tagsToExtend: {'img'},
          builder: (context) => _readerImage(
            context,
            maxHeight: maxImageHeight,
            resolver:
                resolveResourceFile ??
                LocalFulltextCache.resolveActiveResourceFile,
          ),
        ),
      ],
      style: bySpecificity({
        ...sourceStyles,
        'body': themed('body', bodyStyleHtml),
        'p': themed('p', bodyStyleHtml),
        'div': themed('div', bodyStyleHtml),
        'span': themed('span', bodyStyleHtml),
        'h1': themed('h1', headingStyleHtml),
        'h2': themed('h2', headingStyleHtml),
        'h3': themed('h3', headingStyleHtml),
        'h4': themed('h4', headingStyleHtml),
        'h5': themed('h5', headingStyleHtml),
        'h6': themed('h6', headingStyleHtml),
        'a': (sourceStyles['a'] ?? Style()).merge(
          Style(color: readerLinkColor(bg)),
        ),
      }),
    );
  }
}

/// flutter_html draws no tables, yet their text is narrated. Each caption, row and cell
/// becomes a block, in narration order, so it is read and "Play from here" reaches it.
String tablesAsBlocks(String html) => html.replaceAllMapped(
  RegExp(
    r'<(/?)(?:table|caption|thead|tbody|tfoot|tr|td|th)(?=[\s/>])',
    caseSensitive: false,
  ),
  (tag) => '<${tag[1]}div',
);

class ReaderSpanChapterContent extends StatelessWidget {
  const ReaderSpanChapterContent({
    super.key,
    required this.spans,
    required this.source,
    required this.settings,
    required this.fg,
    required this.bodyStyle,
    required this.header,
    required this.activeId,
    required this.spanKeys,
    this.onJumpToSentence,
    this.onPlayFromHere,
  });

  final List<SentenceSpan> spans;

  /// The chapter text the spans were cut from.
  final String source;
  final MirrorAppSettings settings;
  final Color fg;
  final TextStyle bodyStyle;
  final Widget header;
  final String? activeId;
  final Map<String, GlobalKey> spanKeys;
  final ValueChanged<SentenceSpan>? onJumpToSentence;
  final ValueChanged<int>? onPlayFromHere;

  /// Plain-text span fallback. Used when the chapter has no HTML
  /// body or when the user wants sync-highlight playback. Renders
  /// each `SentenceSpan` as its own `Text` so the active sentence
  /// can be highlighted and tapped to jump.
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        const SizedBox(height: 12),
        ...spans.map((s) {
          final isActive = s.id == activeId;
          return Padding(
            key: spanKeys.putIfAbsent(s.id, () => GlobalKey()),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: GestureDetector(
              onTap: () => onJumpToSentence?.call(s),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: isActive
                      ? Colors.yellow.withValues(alpha: 0.35)
                      : Colors.transparent,
                ),
                child: ReaderSentenceText(
                  span: s,
                  source: source,
                  style: bodyStyle,
                  textAlign: flutterTextAlign(settings.readerTextAlignment),
                  onPlayFromHere: onPlayFromHere,
                  onTap: () => onJumpToSentence?.call(s),
                ),
              ),
            ),
          );
        }),
      ],
    );
  }
}

/// One sentence of the plain-text reader. With [onPlayFromHere] its text can be
/// selected and the selection menu offers "Play from here" (the rich reader and the
/// iPhone 16e do the same); the callback gets the UTF-16 offset in [source].
class ReaderSentenceText extends StatefulWidget {
  const ReaderSentenceText({
    super.key,
    required this.span,
    required this.source,
    required this.style,
    required this.textAlign,
    this.onPlayFromHere,
    this.onTap,
  });

  final SentenceSpan span;

  /// The chapter text the span was cut from.
  final String source;
  final TextStyle style;
  final TextAlign textAlign;
  final ValueChanged<int>? onPlayFromHere;
  final VoidCallback? onTap;

  @override
  State<ReaderSentenceText> createState() => _ReaderSentenceTextState();
}

class _ReaderSentenceTextState extends State<ReaderSentenceText> {
  final _selection = SelectionListenerNotifier();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  Widget _menu(BuildContext context, SelectableRegionState region) {
    final items = [...region.contextMenuButtonItems];
    if (_selection.registered &&
        _selection.selection.status == SelectionStatus.uncollapsed) {
      items.insert(
        0,
        ContextMenuButtonItem(
          label: AppLocalizations.of(context)!.readerPlayFromHere,
          onPressed: () {
            final range = _selection.selection.range;
            region.hideToolbar();
            region.clearSelection();
            if (range == null) return;
            widget.onPlayFromHere?.call(
              sentenceSourceOffset(
                widget.source,
                widget.span.startChar,
                widget.span.text,
                math.min(range.startOffset, range.endOffset),
              ),
            );
          },
        ),
      );
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: region.contextMenuAnchors,
      buttonItems: items,
    );
  }

  @override
  Widget build(BuildContext context) {
    // The same Text with or without listening: the paginator measured exactly this.
    final text = Text(
      widget.span.text,
      style: widget.style,
      textAlign: widget.textAlign,
    );
    if (widget.onPlayFromHere == null) return text;
    final onTap = widget.onTap;
    return SelectionArea(
      contextMenuBuilder: _menu,
      child: SelectionListener(
        selectionNotifier: _selection,
        // Inside the SelectionArea, so a tap still jumps to the sentence.
        child: Builder(
          builder: (context) => GestureDetector(
            onTap: onTap == null
                ? null
                : () {
                    context.findAncestorStateOfType<SelectableRegionState>()
                      ?..clearSelection()
                      ..hideToolbar();
                    onTap();
                  },
            child: text,
          ),
        ),
      ),
    );
  }
}

Widget _readerImage(
  ExtensionContext context, {
  required double? maxHeight,
  required File? Function(String uri) resolver,
}) {
  final attributes = context.attributes;
  final alt = Text(attributes['alt'] ?? '');
  final src = attributes['src'] ?? '';
  final width = double.tryParse(attributes['width'] ?? '');
  final height = double.tryParse(attributes['height'] ?? '');
  Widget? image;
  if (src.startsWith('$kFulltextResourceUriScheme://')) {
    final file = resolver(src);
    if (file != null && file.existsSync()) {
      image = Image.file(
        file,
        width: width,
        height: height,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => alt,
      );
    }
  } else {
    final data = src.indexOf('base64,');
    if (src.startsWith('data:') && data >= 0) {
      final bytes = pageImageBytes(src.substring(data + 'base64,'.length));
      if (bytes != null) {
        image = Image.memory(
          bytes,
          width: width,
          height: height,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => alt,
        );
      }
    }
  }
  if (image == null) return alt;
  if (maxHeight == null) return image;
  return ConstrainedBox(
    constraints: BoxConstraints(maxHeight: maxHeight),
    child: image,
  );
}

/// A rule with the book's vertical margins (default 0.5em), resolved once against its font size.
Widget _horizontalRule(Style style, Color fg) {
  final em = style.fontSize?.value ?? 16;
  double resolve(Margin? margin) => switch (margin?.unit) {
    Unit.em || Unit.rem => margin!.value * em,
    Unit.px => margin!.value,
    _ => 0.5 * em,
  };
  return Padding(
    padding: EdgeInsets.only(
      top: resolve(style.margin?.top),
      bottom: resolve(style.margin?.bottom),
    ),
    child: SizedBox(
      width: double.infinity,
      child: Divider(height: 1, thickness: 1, color: fg.withValues(alpha: 0.5)),
    ),
  );
}
