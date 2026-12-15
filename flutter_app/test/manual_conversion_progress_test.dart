import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/conversion/convert_screen.dart';
import 'package:flutter_app/features/conversion/ready_chapters.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_converter_core_json.dart';

String _line(String state, String chapter, int completed, String percent) =>
    '[Rust] unix_ms=1 elapsed_ms=2 since_event_ms=3 state=$state '
    'chapter=$chapter completed=$completed total=3 percent=$percent '
    'engine=Some("piper") model_id="m" voice="v" cached_segments=0 '
    'eta_seconds=None working\n';

Future<LinearProgressIndicator> _pump(WidgetTester tester, String? log) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ManualConversionProgress(
          submitting: true,
          jobId: null,
          historyError: null,
          error: null,
          onRetry: () {},
          log: log,
        ),
      ),
    ),
  );
  return tester.widget(find.byType(LinearProgressIndicator));
}

void main() {
  setUp(FakeConverterCoreJson.install);

  testWidgets('ready chapters play without stopping the running conversion', (
    tester,
  ) async {
    final played = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ManualConversionProgress(
            submitting: true,
            jobId: null,
            historyError: null,
            error: null,
            onRetry: () {},
            readyChapters: const [
              ReadyChapter(
                index: 0,
                title: 'One',
                playable: true,
                audioPath: '/o/1.mp3',
              ),
            ],
            onPlayChapter: played.add,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('play-chapter-0')));
    expect(played, ['/o/1.mp3']);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('a running conversion shows the chapter counts Rust reports', (
    tester,
  ) async {
    final bar = await _pump(
      tester,
      _line('running', 'Some(0)', 0, '10.0') +
          _line('running', 'Some(1)', 1, '42.5'),
    );
    expect(bar.value, closeTo(0.425, 0.0001));
    expect(find.text('Chapters: 1 of 3'), findsOneWidget);
    expect(find.text('Converting chapter 2'), findsOneWidget);
  });

  testWidgets('a running conversion never shows 100% before the result', (
    tester,
  ) async {
    final bar = await _pump(tester, _line('running', 'None', 3, '100.0'));
    expect(bar.value, closeTo(0.99, 0.0001));
    expect(find.text('Chapters: 3 of 3'), findsOneWidget);
    expect(find.textContaining('Converting chapter'), findsNothing);
  });

  testWidgets('without a progress line the bar stays indeterminate', (
    tester,
  ) async {
    final bar = await _pump(tester, null);
    expect(bar.value, isNull);
    expect(find.textContaining('Chapters:'), findsNothing);
  });
}
