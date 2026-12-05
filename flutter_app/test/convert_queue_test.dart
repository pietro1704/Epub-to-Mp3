import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/screens/convert_screen.dart';
import 'package:flutter_app/services/conversion/converter_core_json.dart';
import 'package:flutter_app/state/conversion_queue.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  ConversionStarter? starter,
  String? initialFilePath,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConvertScreen(
          initialFilePath: initialFilePath,
          startConversion: starter,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  final skip = !ConverterCoreJson.available;

  testWidgets('the library hands a book to the form without starting it', (
    tester,
  ) async {
    var started = 0;
    final container = await _pump(
      tester,
      starter: (_) async {
        started++;
        return 'job';
      },
    );
    container.read(manualDownloadRequestProvider.notifier).state =
        '/books/chosen.epub';
    await tester.pumpAndSettle();
    expect(find.text('chosen.epub'), findsOneWidget);
    expect(started, 0);
    expect(container.read(manualDownloadRequestProvider), isNull);
    expect(container.read(conversionQueueProvider).rows, isEmpty);
  });

  testWidgets('the history highlights the running conversion and keeps it afterwards', (
    tester,
  ) async {
    final finish = Completer<String>();
    final container = await _pump(
      tester,
      initialFilePath: '/books/running.epub',
      starter: (_) => finish.future,
    );
    await tester.scrollUntilVisible(
      find.text('Start conversion'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Start conversion'));
    await tester.pump();
    final row = find.byWidgetPredicate(
      (w) => w is ListTile && w.selected && (w.title as Text).data == 'running.epub',
    );
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(row, findsOneWidget);

    finish.complete('job-1');
    await tester.pumpAndSettle();
    final rows = container.read(conversionQueueProvider).rows;
    expect(rows.single['state'], 'completed');
    expect(rows.single['job_id'], 'job-1');
  }, skip: skip);

  test('one conversion runs at a time and the next waits', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final queue = container.read(conversionQueueProvider.notifier);
    queue
      ..add('a', 'A', '/a.epub')
      ..add('b', 'B', '/b.epub')
      ..start('a');
    final running = container.read(conversionQueueProvider);
    expect(running.current, 'a');
    expect(running.next, isNull);
    queue.complete('a', 'job-a');
    final finished = container.read(conversionQueueProvider);
    expect(finished.next, 'b');
    expect(finished.rows.map((e) => e['id']), ['b', 'a']);
  }, skip: skip);
}
