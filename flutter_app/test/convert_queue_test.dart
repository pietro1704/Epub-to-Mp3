import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/conversion/convert_screen.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/conversion/conversion_queue.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  ConversionStarter? starter,
  Future<void> Function()? cancelConversion,
  String? initialFilePath,
  Locale? locale,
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
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConvertScreen(
          initialFilePath: initialFilePath,
          startConversion: starter,
          cancelConversion: cancelConversion,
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

  test('move, pause and resume delegate to Rust and guard stale attempts', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final queue = container.read(conversionQueueProvider.notifier);
    queue
      ..add('a', 'A', '/a.epub')
      ..add('b', 'B', '/b.epub')
      ..add('c', 'C', '/c.epub')
      ..start('a')
      ..move('c', 0);

    var state = container.read(conversionQueueProvider);
    expect(state.rows.map((e) => e['id']), ['a', 'c', 'b']);

    // Pausing a waiting entry keeps its place but Rust skips it as next.
    queue.pause('c');
    state = container.read(conversionQueueProvider);
    expect(state.entry('c')?['state'], 'paused');
    expect(state.rows.map((e) => e['id']), ['a', 'c', 'b']);

    // Pausing the running entry advances its attempt and rejects stale completion.
    final oldAttempt = state.attemptOf('a');
    queue.pause('a');
    state = container.read(conversionQueueProvider);
    expect(state.entry('a')?['state'], 'paused');
    expect(state.attemptOf('a'), greaterThan(oldAttempt));
    expect(state.next, 'b');

    queue.complete('a', 'stale-job', attempt: oldAttempt);
    expect(container.read(conversionQueueProvider).entry('a')?['state'], 'paused');

    queue.resume('c');
    expect(container.read(conversionQueueProvider).entry('c')?['state'], 'queued');
  }, skip: skip);

  testWidgets('pausing a waiting row skips it and resuming starts it when idle', (
    tester,
  ) async {
    final startedPaths = <String>[];
    final completers = <String, Completer<String>>{};
    final container = await _pump(
      tester,
      initialFilePath: '/books/first.epub',
      starter: (req) {
        startedPaths.add(req.filePath);
        final c = Completer<String>();
        completers[req.filePath] = c;
        return c.future;
      },
    );

    await tester.scrollUntilVisible(
      find.text('Start conversion'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Start conversion'));
    await tester.pump();

    final queue = container.read(conversionQueueProvider.notifier);
    queue
      ..add('second', 'second.epub', '/books/second.epub')
      ..add('third', 'third.epub', '/books/third.epub');
    await tester.pump();

    final pauseSecond = find.byKey(const ValueKey('queue-pause-second'));
    await tester.scrollUntilVisible(
      pauseSecond,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(pauseSecond);
    await tester.pump();
    await tester.tap(pauseSecond);
    await tester.pump();
    expect(find.text('Paused'), findsOneWidget);

    // Completing first skips paused second and starts third.
    completers['/books/first.epub']!.complete('job-1');
    await tester.pump();
    await tester.pump();
    expect(startedPaths, ['/books/first.epub', '/books/third.epub']);

    // Completing third leaves second paused (nothing starts automatically).
    completers['/books/third.epub']!.complete('job-3');
    await tester.pumpAndSettle();
    expect(startedPaths, ['/books/first.epub', '/books/third.epub']);

    // Resuming second while idle starts it immediately.
    final resumeSecond = find.byKey(const ValueKey('queue-resume-second'));
    await tester.scrollUntilVisible(
      resumeSecond,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(resumeSecond);
    await tester.pump();
    await tester.tap(resumeSecond);
    await tester.pump();
    expect(startedPaths, [
      '/books/first.epub',
      '/books/third.epub',
      '/books/second.epub',
    ]);
    completers['/books/second.epub']!.complete('job-2');
    await tester.pumpAndSettle();
  }, skip: skip);

  testWidgets('pausing the running row stops it cleanly and advances to next queued', (
    tester,
  ) async {
    final startedPaths = <String>[];
    final completers = <String, Completer<String>>{};
    String? currentPath;
    final container = await _pump(
      tester,
      initialFilePath: '/books/alpha.epub',
      starter: (req) {
        currentPath = req.filePath;
        startedPaths.add(req.filePath);
        final c = Completer<String>();
        completers[req.filePath] = c;
        return c.future;
      },
      cancelConversion: () async {
        final path = currentPath;
        if (path != null && !(completers[path]?.isCompleted ?? true)) {
          completers[path]!.completeError(StateError('Conversion cancelled'));
        }
      },
    );

    await tester.scrollUntilVisible(
      find.text('Start conversion'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Start conversion'));
    await tester.pump();

    final runningId = container.read(conversionQueueProvider).current!;
    container
        .read(conversionQueueProvider.notifier)
        .add('beta', 'beta.epub', '/books/beta.epub');
    await tester.pump();

    final pauseRunning = find.byKey(ValueKey('queue-pause-$runningId'));
    await tester.scrollUntilVisible(
      pauseRunning,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(pauseRunning);
    await tester.pump();
    await tester.pump();

    // Alpha is paused without showing a failure error, and beta is now running.
    final state = container.read(conversionQueueProvider);
    expect(state.entry(runningId)?['state'], 'paused');
    expect(state.current, 'beta');
    expect(startedPaths, ['/books/alpha.epub', '/books/beta.epub']);
    expect(find.textContaining('Conversion cancelled'), findsNothing);

    completers['/books/beta.epub']!.complete('job-beta');
    await tester.pumpAndSettle();
  }, skip: skip);

  testWidgets('dragging a waiting row reorders the queue in Rust', (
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

    final queue = container.read(conversionQueueProvider.notifier);
    queue
      ..add('first-wait', 'first-wait.epub', '/books/first-wait.epub')
      ..add('second-wait', 'second-wait.epub', '/books/second-wait.epub');
    await tester.pump();

    final secondHandle = find.byKey(const ValueKey('queue-drag-second-wait'));
    final firstRow = find.byKey(const ValueKey('queue-first-wait'));
    await tester.scrollUntilVisible(
      secondHandle,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(secondHandle);
    await tester.pump();
    final start = tester.getCenter(secondHandle);
    final firstCenter = tester.getCenter(firstRow).dy;
    final gesture = await tester.startGesture(start);
    await tester.pump();
    await gesture.moveTo(Offset(start.dx, firstCenter));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    final waitingIds = container
        .read(conversionQueueProvider)
        .rows
        .where((e) => e['state'] == 'queued' || e['state'] == 'paused')
        .map((e) => e['id'])
        .toList();
    expect(waitingIds, ['second-wait', 'first-wait']);

    finish.complete('job-running');
    await tester.pump();
  }, skip: skip);

  testWidgets('pt-BR localizes paused status and pause/resume/reorder tooltips', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      locale: const Locale('pt', 'BR'),
      starter: (_) => Completer<String>().future,
    );
    container.read(conversionQueueProvider.notifier)
      ..add('w1', 'um.epub', '/um.epub')
      ..add('w2', 'dois.epub', '/dois.epub')
      ..pause('w1');
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('queue-w1'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Pausada'), findsOneWidget);
    expect(find.byTooltip('Retomar'), findsOneWidget);
    expect(find.byTooltip('Pausar'), findsOneWidget);
    expect(find.byTooltip('Reordenar'), findsNWidgets(2));
  }, skip: skip);
}
