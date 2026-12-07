import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../models/app_settings.dart';
import '../models/ebook_fulltext.dart';
import '../services/storage/local_fulltext_cache.dart';
import '../services/storage/local_fulltext_resources.dart';
import 'page_image_bytes.dart';
import 'reader_typography.dart';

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

const inlineStyleClass = 'reader-inline-';
const _importantClass = 'reader-important-';

/// flutter_html ranks selector rules above a `style` attribute, so a publisher `p.flush` beat
/// `style="text-indent: 0"`. Each inline style becomes a class rule that [bySpecificity] ranks
/// last, as a style attribute does in a browser. Returns the rewritten (html, css).
(String, String) inlineStylesAsRules(String html, String css) {
  if (!html.contains('style=')) return (html, css);
  final fragment = html_parser.parseFragment(html);
  final rules = StringBuffer();
  var n = 0;
  for (final element in fragment.querySelectorAll('[style]')) {
    final declarations = element.attributes['style']!;
    if (declarations.trim().isEmpty) continue;
    final name = '$inlineStyleClass${n++}';
    element.classes.add(name);
    rules.writeln('.$name { $declarations }');
  }
  if (n == 0) return (html, css);
  return (fragment.outerHtml, '$css\n$rules');
}

(String, String) _bookRules(String html, String css) {
  final (inlined, rules) = inlineStylesAsRules(html, css);
  return importantBoxesAsRules(inlined, rules);
}

/// Orders selectors so a more specific rule is applied later and wins (element, then class,
/// then element.class), keeping source order within the same specificity.
Map<String, Style> bySpecificity(Map<String, Style> styles) {
  int weight(String selector) => selector.startsWith('.$_importantClass')
      ? 2000
      : selector.startsWith('.$inlineStyleClass')
      ? 1000
      : '.'.allMatches(selector).length * 10 +
            (RegExp(r'^[a-zA-Z]').hasMatch(selector) ? 1 : 0);
  final entries = styles.entries.toList();
  final order = {for (var i = 0; i < entries.length; i++) entries[i].key: i};
  entries.sort((a, b) {
    final byWeight = weight(a.key).compareTo(weight(b.key));
    return byWeight != 0 ? byWeight : order[a.key]!.compareTo(order[b.key]!);
  });
  return {for (final e in entries) e.key: e.value};
}

/// flutter_html tests every rule against every node of the chapter, and a book-wide
/// sheet holds mostly rules for other chapters: those naming a class or id that this
/// one lacks are dropped.
Map<String, Style> rulesInUse(Map<String, Style> styles, String html) {
  final fragment = html_parser.parseFragment(html);
  final present = <String>{
    for (final element in fragment.querySelectorAll('[class]'))
      for (final name in element.classes) '.$name',
    for (final element in fragment.querySelectorAll('[id]')) '#${element.id}',
  };
  // Attributes, `:not()` and escapes can hold names the chapter need not have.
  final opaque = RegExp(r'[\[(\\]');
  final named = RegExp(r'[.#][^\s.#:>+~,*]+');
  return {
    for (final MapEntry(:key, :value) in styles.entries)
      if (opaque.hasMatch(key) ||
          named.allMatches(key).every((m) => present.contains(m[0])))
        key: value,
  };
}

/// The innermost `selectors { body }` rules of [css], in one pass. A regular
/// expression retries from every character of a long run without braces, such as
/// an embedded font, which froze the app for most of a minute.
Iterable<(String, String)> _cssRules(String css) sync* {
  var start = 0;
  int? open;
  for (var i = 0; i < css.length; i++) {
    final unit = css.codeUnitAt(i);
    if (unit == 0x7b /* { */) {
      if (open != null) start = open + 1;
      open = i;
    } else if (unit == 0x7d /* } */) {
      if (open != null && open > start) {
        yield (css.substring(start, open), css.substring(open + 1, i));
      }
      open = null;
      start = i + 1;
    }
  }
}

/// The reader fonts have no small-cap glyphs and flutter_html does not inherit `text-transform`,
/// so text under a `font-variant: small-caps` rule becomes capitals, lowercase ones at 80%
/// (as the Apple reader does).
String withSmallCaps(String html, String? css) {
  // `font-variant`, or the keyword inside the `font` shorthand.
  const declaration =
      r'(?:font-variant(?:-caps)?\s*:\s*small-caps'
      r'''|(?<![-\w])font\s*:[^;{}"']*?(?<![-\w])small-caps(?![-\w]))''';
  final inline = RegExp(declaration, caseSensitive: false);
  final inCss = css != null && css.toLowerCase().contains('small-caps');
  if (!inCss && !inline.hasMatch(html)) return html;
  final fragment = html_parser.parseFragment(html);
  final marked = <dom.Element>{};
  for (final (selectors, body) in _cssRules(css ?? '')) {
    if (!inline.hasMatch(body)) continue;
    for (final raw in selectors.split(',')) {
      final selector = raw.trim();
      if (selector.isEmpty || selector.startsWith('@')) continue;
      try {
        marked.addAll(fragment.querySelectorAll(selector));
      } catch (_) {
        // A selector the parser does not support stays unstyled.
      }
    }
  }
  // A style attribute (the book's own, or one inside the chapter) is not in the sheet.
  for (final element in fragment.querySelectorAll('[style]')) {
    if (inline.hasMatch(element.attributes['style'] ?? '')) marked.add(element);
  }
  if (marked.isEmpty) return html;
  final lower = RegExp(r'[^\p{Lu}\P{L}]+', unicode: true);
  void convert(dom.Node node) {
    for (final child in node.nodes.toList()) {
      if (child is dom.Text) {
        final text = child.data;
        if (!lower.hasMatch(text)) continue;
        final parts = <dom.Node>[];
        var at = 0;
        for (final m in lower.allMatches(text)) {
          if (m.start > at) parts.add(dom.Text(text.substring(at, m.start)));
          final span = dom.Element.tag('span')
            ..attributes['style'] = 'font-size: 80%'
            ..append(dom.Text(m.group(0)!.toUpperCase()));
          parts.add(span);
          at = m.end;
        }
        if (at < text.length) parts.add(dom.Text(text.substring(at)));
        for (final part in parts) {
          child.parentNode!.insertBefore(part, child);
        }
        child.remove();
      } else {
        convert(child);
      }
    }
  }

  for (final element in marked) {
    convert(element);
  }
  return fragment.outerHtml;
}

/// Drops `height: N%` declarations from book CSS. Against an auto-height parent a
/// percentage height computes to auto, but flutter_html lays it out as zero, which
/// hid e.g. a book's full-page map (`.style20 { height: 95% }`).
String withoutPercentHeights(String css) => css.replaceAll(
  RegExp(
    r'(?<![\w-])height\s*:\s*[\d.]+%\s*(!important)?\s*;?',
    caseSensitive: false,
  ),
  '',
);

/// EPUB covers are often a picture wrapped in SVG (Apple and web show them): each `<image>`
/// becomes a plain `<img>` and the rest of the drawing is dropped.
String svgPicturesAsImages(String html) => html.replaceAllMapped(
  RegExp(r'<svg\b[^>]*>.*?</svg>', caseSensitive: false, dotAll: true),
  (svg) => RegExp(
    r'''<image\b[^>]*?\b(?:xlink:)?href\s*=\s*("([^"]*)"|'([^']*)')[^>]*>''',
    caseSensitive: false,
    dotAll: true,
  ).allMatches(svg[0]!).map((m) => '<img src="${m[2] ?? m[3]}"/>').join(),
);

final _important = RegExp(r'\s*!\s*important\s*$', caseSensitive: false);

/// The value each element takes for each property [read] returns from a declaration block,
/// without `!important`: by importance, then the style attribute, then specificity, then order.
Map<dom.Element, Map<String, String>> _cascade(
  dom.Document document,
  dom.Element root,
  String? css,
  Map<String, String> Function(String declarations) read,
) {
  final declared = <dom.Element, Map<String, (int, String)>>{};
  void declare(dom.Element element, int weight, Map<String, String> values) {
    final own = declared.putIfAbsent(element, () => {});
    for (final MapEntry(:key, :value) in values.entries) {
      final total = weight + (_important.hasMatch(value) ? 100000 : 0);
      // Later rules of the same weight win, as in a browser.
      if (total >= (own[key]?.$1 ?? 0)) {
        own[key] = (total, value.replaceFirst(_important, '').trim());
      }
    }
  }

  final sheet = (css ?? '').replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '');
  for (final (selectors, body) in _cssRules(sheet)) {
    final values = read(body);
    if (values.isEmpty) continue;
    for (final raw in selectors.split(',')) {
      final selector = raw.trim();
      if (selector.isEmpty || selector.startsWith('@')) continue;
      try {
        for (final element in _selectElements(document, selector)) {
          declare(element, _specificity(selector), values);
        }
      } catch (_) {
        // A selector the parser does not support stays unstyled.
      }
    }
  }
  for (final element in root.querySelectorAll('[style]')) {
    declare(element, 10000, read(element.attributes['style']!));
  }
  return {
    for (final MapEntry(:key, :value) in declared.entries)
      key: {for (final e in value.entries) e.key: e.value.$2},
  };
}

final _attributeSelector = RegExp(r'''\[(?:"[^"]*"|'[^']*'|[^\]"'])*\]''');

int _specificity(String selector) {
  final attributes = _attributeSelector.allMatches(selector).length;
  // `:not()` weighs only what it holds.
  final rest = selector
      .replaceAll(_attributeSelector, '')
      .replaceAll(RegExp(r':not\('), ' ')
      .replaceAll(')', ' ');
  return '#'.allMatches(rest).length * 100 +
      (attributes + RegExp(r'[.:]').allMatches(rest).length) * 10 +
      RegExp(r'(^|[\s>+~])[a-zA-Z]').allMatches(rest).length;
}

/// flutter_html drops `!important`, so the box declarations carrying it become a class rule
/// of each element they reach, which [bySpecificity] ranks above every other rule.
(String, String) importantBoxesAsRules(String html, String css) {
  if (!css.contains('!') && !html.contains('!')) return (html, css);
  final document = html_parser.parse('');
  final root = document.body!
    ..nodes.addAll(html_parser.parseFragment(html).nodes.toList());
  final declared = _cascade(document, root, css, (declarations) {
    final values = <String, String>{};
    for (final declaration in declarations.split(';')) {
      final colon = declaration.indexOf(':');
      if (colon < 0) continue;
      final property = declaration.substring(0, colon).trim().toLowerCase();
      final value = declaration.substring(colon + 1).trim();
      if (RegExp(r'^(margin|padding)(-(top|right|bottom|left))?$')
              .hasMatch(property) &&
          _important.hasMatch(value)) {
        values[property] = value;
      }
    }
    return values;
  });
  final rules = StringBuffer();
  var n = 0;
  for (final MapEntry(key: element, value: values) in declared.entries) {
    if (values.isEmpty) continue;
    final name = '$_importantClass${n++}';
    element.classes.add(name);
    rules.writeln(
      '.$name { ${values.entries.map((e) => '${e.key}: ${e.value}').join('; ')} }',
    );
  }
  if (n == 0) return (html, css);
  final plain = css.replaceAll(
    RegExp(r'\s*!\s*important', caseSensitive: false),
    '',
  );
  return (root.innerHtml, '$plain\n$rules');
}

/// The elements matched by [selector], from its last compound backwards, trying every ancestor
/// or sibling a combinator allows: the parser's own matcher does not go back to try another one.
/// It still matches tags, ids and classes; attributes and pseudo-classes are checked here.
Iterable<dom.Element> _selectElements(dom.Document document, String selector) {
  final compounds = <String>[];
  final combinators = <String>[];
  var combinator = ' ';
  for (final token in RegExp(
    r'''\s*([>+~])\s*|\s+|((?:\[(?:"[^"]*"|'[^']*'|[^\]"'])*\]|\((?:[^()\[]|\[[^\]]*\])*\)|[^\s>+~\[(])+)''',
  ).allMatches(selector)) {
    final compound = token[2];
    if (compound == null) {
      combinator = token[1] ?? combinator;
      continue;
    }
    if (compounds.isNotEmpty) combinators.add(combinator);
    compounds.add(compound);
    combinator = ' ';
  }
  if (compounds.isEmpty) return const [];
  final found = compounds.map((c) => _compoundMatcher(document, c)).toList();
  if (found.contains(null)) return const [];
  final matchers = found.nonNulls.toList();

  Iterable<dom.Element> related(dom.Element element, String combinator) sync* {
    final parent = element.parent;
    if (combinator == '>' || combinator == ' ') {
      for (var up = parent; up != null; up = up.parent) {
        yield up;
        if (combinator == '>') return;
      }
    } else if (parent != null) {
      final siblings = parent.children;
      for (var i = siblings.indexOf(element) - 1; i >= 0; i--) {
        yield siblings[i];
        if (combinator == '+') return;
      }
    }
  }

  bool matches(int index, dom.Element element) =>
      matchers[index](element) &&
      (index == 0 ||
          related(
            element,
            combinators[index - 1],
          ).any((other) => matches(index - 1, other)));

  return document
      .querySelectorAll('*')
      .where((element) => matches(compounds.length - 1, element));
}

typedef _Matcher = bool Function(dom.Element);

/// Null when the compound holds syntax that is not supported, so its selector matches nothing.
_Matcher? _compoundMatcher(
  dom.Document document,
  String compound, {
  bool negated = false,
}) {
  final parts = RegExp(
    '${_attributeSelector.pattern}|:[-\\w]+(?:\\([^)]*\\))?',
  );
  final name = compound.replaceAll(parts, '');
  if (name.contains(RegExp(r'[\s>+~:()\[\]]'))) return null;
  final named = name.isEmpty ? null : document.querySelectorAll(name).toSet();
  final checks = <_Matcher>[if (named != null) named.contains];
  for (final match in parts.allMatches(compound)) {
    final part = match[0]!;
    final _Matcher? check;
    if (part.startsWith('[')) {
      check = _attributeMatcher(part);
    } else if (part.startsWith(':not(') && !negated) {
      final inner = _compoundMatcher(
        document,
        part.substring(5, part.length - 1).trim(),
        negated: true,
      );
      check = inner == null ? null : (element) => !inner(element);
    } else {
      check = switch (part.toLowerCase()) {
        ':first-child' => (e) => e.parent?.children.first == e,
        ':last-child' => (e) => e.parent?.children.last == e,
        ':first-of-type' =>
          (e) =>
              e.parent?.children.firstWhere(
                (s) => s.localName == e.localName,
              ) ==
              e,
        _ => null,
      };
    }
    if (check == null) return null;
    checks.add(check);
  }
  return (element) => checks.every((check) => check(element));
}

/// `[name]` and `[name op value]`; `epub|type` names the `epub:type` attribute.
_Matcher? _attributeMatcher(String selector) {
  final match = RegExp(
    r'''^\[\s*([-\w:]+(?:\|[-\w]+)?)\s*(?:([~|^$*]?=)\s*(?:"([^"]*)"|'([^']*)'|([^\s"'\]]+))\s*)?\]$''',
  ).firstMatch(selector);
  if (match == null) return null;
  final name = match[1]!.replaceFirst('|', ':').toLowerCase();
  final operator = match[2];
  final wanted = match[3] ?? match[4] ?? match[5] ?? '';
  return (element) {
    final value = element.attributes[name];
    if (value == null) return false;
    return switch (operator) {
      null => true,
      '=' => value == wanted,
      '~=' => value.split(RegExp(r'\s+')).contains(wanted),
      '|=' => value == wanted || value.startsWith('$wanted-'),
      '^=' => wanted.isNotEmpty && value.startsWith(wanted),
      r'$=' => wanted.isNotEmpty && value.endsWith(wanted),
      _ => wanted.isNotEmpty && value.contains(wanted),
    };
  };
}

const _indentTag = 'reader-indent';

/// The character of the indent run: an invisible character that books practically
/// never hold, so copied text can drop it without touching the book's own text. It is
/// whitespace to Dart (the narration map skips it) but not to the text engine, which
/// would otherwise collapse it at the start of a justified line.
const readerIndentSpace = '\uFEFF';

/// The indent run for [width] logical pixels. The text engine lays out a run with
/// letter spacing `s` as `n * s` wide but draws it `(n + 0.5) * s` wide, pushing the
/// first line past the right margin by `s / 2`; many characters keep that under a
/// quarter pixel.
TextSpan readerIndentRun(double width) {
  final count = math.max(1, (width * 2).ceil());
  return TextSpan(
    text: readerIndentSpace * count,
    style: TextStyle(fontSize: 0.01, letterSpacing: width / (count + 0.5)),
  );
}

/// flutter_html has no `text-indent`, so each indented paragraph starts with an empty
/// [_indentTag] drawn as a blank run of that width. It is whitespace to the narration
/// map, which skips leading whitespace, so source offsets do not move. A widget spacer
/// would not do: a paragraph holding one is left out of the map.
String withTextIndent(String html, String? css, double fontSize) {
  if (!html.contains('text-indent') &&
      !(css?.contains('text-indent') ?? false)) {
    return html;
  }
  // A whole document, so selectors may start at `html` or `body`.
  final document = html_parser.parse('');
  final root = document.body!
    ..nodes.addAll(html_parser.parseFragment(html).nodes.toList());
  final declared = _cascade(document, root, css, (declarations) {
    final all = RegExp(
      r'(?:^|;)\s*text-indent\s*:\s*([^;]+)',
      caseSensitive: false,
    ).allMatches(declarations).map((m) => m[1]!).toList();
    final value = all.where(_important.hasMatch).lastOrNull ?? all.lastOrNull;
    return value == null ? const {} : {'text-indent': value.toLowerCase()};
  });

  const blocks = {
    'address',
    'article',
    'aside',
    'blockquote',
    'body',
    'dd',
    'div',
    'dl',
    'dt',
    'figcaption',
    'figure',
    'footer',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'header',
    'li',
    'main',
    'nav',
    'ol',
    'p',
    'pre',
    'section',
    'table',
    'tbody',
    'td',
    'th',
    'tr',
    'ul',
  };
  var changed = false;
  void visit(dom.Element element, String? inherited) {
    final value = declared[element]?['text-indent'] ?? inherited;
    final children = element.children.toList();
    final holdsBlocks = children.any((c) => blocks.contains(c.localName));
    // `text-indent` is inherited: it applies where the paragraph's own text is.
    if (value != null &&
        !holdsBlocks &&
        blocks.contains(element.localName) &&
        element.text.trim().isNotEmpty) {
      final width = _indentPixels(value, fontSize);
      if (width > 0) {
        element.nodes.insert(
          0,
          dom.Element.tag(_indentTag)..attributes['width'] = '$width',
        );
        changed = true;
      }
    }
    for (final child in children) {
      visit(child, value);
    }
  }

  final inherited =
      declared[root]?['text-indent'] ??
      declared[document.documentElement]?['text-indent'];
  for (final element in root.children.toList()) {
    visit(element, inherited);
  }
  return changed ? root.innerHtml : html;
}

/// A positive CSS length in logical pixels; percentages and hanging indents give 0.
double _indentPixels(String value, double fontSize) {
  final match = RegExp(r'^([0-9]*\.?[0-9]+)(px|pt|em|rem)$').firstMatch(value);
  if (match == null) return 0;
  final scale = switch (match[2]) {
    'pt' => 4 / 3,
    'em' || 'rem' => fontSize,
    _ => 1.0,
  };
  return double.parse(match[1]!) * scale;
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
      color: fg,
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
      color: fg,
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
        : _bookRules(smallCapsHtml, rawCss);
    final sourceStyles = bookCss == null
        ? <String, Style>{}
        : rulesInUse(Style.fromCss(bookCss, null), pageHtml);
    return Html(
      // The rules go once, in `style`: a `<style>` block would apply them all again.
      data: svgPicturesAsImages(tablesAsBlocks(pageHtml)),
      // Not onLinkTap: flutter_html then keeps `#id` links and scrolls by itself,
      // past the page boundaries and the link preview.
      onAnchorTap: (url, _, _) => onLinkTap?.call(url),
      extensions: [
        TagExtension.inline(
          tagsToExtend: {_indentTag},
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
        'body': (sourceStyles['body'] ?? Style()).merge(bodyStyleHtml),
        'p': (sourceStyles['p'] ?? Style()).merge(bodyStyleHtml),
        'div': (sourceStyles['div'] ?? Style()).merge(bodyStyleHtml),
        'span': (sourceStyles['span'] ?? Style()).merge(bodyStyleHtml),
        'h1': (sourceStyles['h1'] ?? Style()).merge(headingStyleHtml),
        'h2': (sourceStyles['h2'] ?? Style()).merge(headingStyleHtml),
        'h3': (sourceStyles['h3'] ?? Style()).merge(headingStyleHtml),
        'h4': (sourceStyles['h4'] ?? Style()).merge(headingStyleHtml),
        'h5': (sourceStyles['h5'] ?? Style()).merge(headingStyleHtml),
        'h6': (sourceStyles['h6'] ?? Style()).merge(headingStyleHtml),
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
    required this.settings,
    required this.fg,
    required this.bodyStyle,
    required this.header,
    required this.activeId,
    required this.spanKeys,
    this.onJumpToSentence,
  });

  final List<SentenceSpan> spans;
  final MirrorAppSettings settings;
  final Color fg;
  final TextStyle bodyStyle;
  final Widget header;
  final String? activeId;
  final Map<String, GlobalKey> spanKeys;
  final ValueChanged<SentenceSpan>? onJumpToSentence;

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
                child: Text(
                  s.text,
                  style: bodyStyle,
                  textAlign: flutterTextAlign(settings.readerTextAlignment),
                ),
              ),
            ),
          );
        }),
      ],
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
