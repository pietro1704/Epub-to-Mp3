import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/reader/reader_chapter_content.dart';

// Parity with Apple #1944 (a style stays on its own paragraph after an epigraph or a div)
// and #1946 (p.class rules and class precedence over a later element rule).
Future<void> _show(WidgetTester tester, String html, String css) async {
  SharedPreferences.setMockInitialValues({});
  final settings = MirrorAppSettings(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 400,
            child: ReaderHtmlChapterContent(
              html: html,
              css: css,
              settings: settings,
              bg: Colors.white,
              fg: Colors.black,
              bodyStyle: const TextStyle(fontSize: 18),
              headingStyle: const TextStyle(fontSize: 24),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

double _left(WidgetTester tester, String text) =>
    tester.getTopLeft(find.textContaining(text, findRichText: true)).dx;

void main() {
  smallCapsTests();
  marginInlineTests();
  testWidgets('p.class rule applies to that paragraph only', (tester) async {
    await _show(
      tester,
      '<p>plain</p><p class="note">noted</p>',
      'p.note { margin-left: 60px; }',
    );
    expect(_left(tester, 'noted') - _left(tester, 'plain'), greaterThan(40));
  });

  testWidgets('a class rule beats an element rule that comes later', (
    tester,
  ) async {
    await _show(
      tester,
      '<p>plain</p><p class="note">noted</p>',
      'p.note { margin-left: 60px; }\np { margin-left: 5px; }',
    );
    expect(_left(tester, 'noted') - _left(tester, 'plain'), greaterThan(40));
  });

  testWidgets('a style stays on its paragraph after an epigraph and a div', (
    tester,
  ) async {
    await _show(
      tester,
      '<blockquote><p>epigraph</p></blockquote><div>divtext</div>'
      '<p>after</p><p class="note">noted</p>',
      'p.note { margin-left: 60px; }',
    );
    expect(_left(tester, 'noted') - _left(tester, 'after'), greaterThan(40));
    expect((_left(tester, 'divtext') - _left(tester, 'after')).abs(), lessThan(1));
  });
}

void marginInlineTests() {
  testWidgets('a wrapper margin-left indents its paragraph (Apple #1951)', (
    tester,
  ) async {
    await _show(
      tester,
      '<p>plain</p><div class="epi"><p>epigraph</p></div>',
      '.epi { margin-left: 50px; }',
    );
    expect(_left(tester, 'epigraph') - _left(tester, 'plain'), greaterThan(40));
  });

  testWidgets('a paragraph own margin-left indents its first line', (
    tester,
  ) async {
    await _show(
      tester,
      '<p>plain</p><p class="in">indented</p>',
      '.in { margin-left: 30px; }',
    );
    expect(_left(tester, 'indented') - _left(tester, 'plain'), greaterThan(20));
  });

  testWidgets('an inline style beats a publisher p.class rule (Apple #1952)', (
    tester,
  ) async {
    await _show(
      tester,
      '<p>plain</p><p class="flush" style="margin-left: 0">flushed</p>',
      'p.flush { margin-left: 60px; }',
    );
    expect(_left(tester, 'flushed') - _left(tester, 'plain'), lessThan(5));
  });
}

void smallCapsTests() {
  testWidgets('font-variant: small-caps shows lowercase as smaller capitals', (
    tester,
  ) async {
    await _show(
      tester,
      '<p>plain</p><p class="sc">Small caps</p>',
      'p.sc { font-variant: small-caps; }',
    );
    expect(
      find.textContaining('SMALL CAPS', findRichText: true),
      findsOneWidget,
    );
    final sizes = <double>{};
    tester
        .widget<RichText>(
          find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText() == 'SMALL CAPS',
          ),
        )
        .text
        .visitChildren((span) {
          if (span is TextSpan) {
            final size = span.style?.fontSize;
            if (size != null && span.text != null) sizes.add(size);
          }
          return true;
        });
    expect(sizes.length, greaterThan(1), reason: 'lowercase runs are smaller');
  });

  testWidgets('an inline font-variant: small-caps style shows smaller capitals', (
    tester,
  ) async {
    await _show(
      tester,
      '<p>plain</p><p><span style="font-variant:small-caps">Small caps</span></p>',
      'p { margin: 0; }',
    );
    expect(
      find.textContaining('SMALL CAPS', findRichText: true),
      findsOneWidget,
    );
  });
}
