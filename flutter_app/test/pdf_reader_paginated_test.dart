import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/reader/pdf_reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/reader_scope.dart';

class _Page extends Fake implements PdfPage {
  @override
  double get width => 600;
  @override
  double get height => 800;
}

// The Paginated reader setting shows one PDF page at a time, as on iOS and the Mac.
void main() {
  const portrait = Size(400, 800);
  const landscape = Size(800, 400);

  Future<PdfViewerParams> open(
    WidgetTester t, {
    required ReaderLayout layout,
    Size size = portrait,
    List<int>? went,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'reader.pdf.page.b': 2});
    final prefs = await SharedPreferences.getInstance();
    await t.pumpWidget(
      readerScope(
        prefs,
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PdfReaderScreen(
            bookId: 'b',
            title: 'A PDF',
            filePath: '/tmp/x.pdf',
            prefs: prefs,
            layout: layout,
            pageCount: 3,
            loadDocument: () async {},
            goToPage: (p) async => went?.add(p),
            viewerBuilder: (c, p, i, o) => const SizedBox(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return (t.state(
      find.byType(PdfReaderScreen),
    ) as PdfViewerParamsSource).viewerParams;
  }

  final pages = [_Page(), _Page(), _Page()];

  testWidgets('Paginated keeps one page in view', (t) async {
    final params = await open(t, layout: ReaderLayout.paginated);
    expect(params.layoutPages, isNotNull);
    final layout = params.layoutPages!(pages, params);
    final first = layout.pageLayouts[0];
    final second = layout.pageLayouts[1];
    // Side by side, far enough apart that a neighbour never shows in a wide window.
    expect(second.top, first.top);
    expect(second.left - first.right, greaterThanOrEqualTo(1600));

    // A pan towards the next page stays on the page being read.
    final panned = Matrix4.identity()
      ..setTranslationRaw(200 - (second.center.dx - 700), 400 - 400, 0);
    final held = params.normalizeMatrix!(panned, portrait, layout, null);
    final centre = 200 - held.storage[12];
    expect(centre, inInclusiveRange(second.left, second.right));
    expect(centre - 200, greaterThanOrEqualTo(second.left - 0.001));
  });

  testWidgets('a horizontal swipe and the arrow keys turn one page', (t) async {
    final went = <int>[];
    final params = await open(t, layout: ReaderLayout.paginated, went: went);
    params.onInteractionEnd!(
      ScaleEndDetails(
        velocity: const Velocity(pixelsPerSecond: Offset(-900, 20)),
      ),
    );
    await t.pumpAndSettle();
    expect(went, [3]);
    params.onInteractionEnd!(
      ScaleEndDetails(
        velocity: const Velocity(pixelsPerSecond: Offset(900, 0)),
      ),
    );
    await t.pumpAndSettle();
    expect(went, [3, 2]);
    expect(params.onKey, isNotNull);
  });

  testWidgets('Scrolling keeps the continuous document', (t) async {
    final params = await open(t, layout: ReaderLayout.scrolling);
    expect(params.layoutPages, isNull);
    expect(params.normalizeMatrix, isNull);
  });

  testWidgets('a phone in landscape scrolls, as on the iPhone', (t) async {
    final params = await open(
      t,
      layout: ReaderLayout.paginated,
      size: landscape,
    );
    expect(params.layoutPages, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  // Pietro (2026-12-13): on the tablet, swiping did not turn the page. A tablet is wide
  // enough to show a whole page in landscape, so it pages like a desktop window.
  testWidgets('a tablet in landscape pages, so a swipe turns the page', (
    t,
  ) async {
    final params = await open(
      t,
      layout: ReaderLayout.paginated,
      size: const Size(1280, 800),
    );
    expect(params.layoutPages, isNotNull);
    expect(params.onInteractionEnd, isNotNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a desktop window pages in landscape, as on the Mac', (t) async {
    final params = await open(
      t,
      layout: ReaderLayout.paginated,
      size: landscape,
    );
    expect(params.layoutPages, isNotNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('switching the layout keeps the page being read', (t) async {
    final went = <int>[];
    await open(t, layout: ReaderLayout.scrolling, went: went);
    await open(t, layout: ReaderLayout.paginated, went: went);
    await t.pumpAndSettle();
    expect(went, [2]);
  });
}
