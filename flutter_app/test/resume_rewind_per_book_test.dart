import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/app_settings.dart';
import 'package:flutter_app/features/settings/reading_preferences_screen.dart';
import 'package:flutter_app/features/settings/settings_screen.dart';
import 'package:flutter_app/features/conversion/converter_core_json.dart';
import 'package:flutter_app/features/playback/resume_rewind.dart';
import 'package:flutter_app/features/library/storage/resume_store.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// RESUME-REWIND-PER-BOOK: each book can choose its own brief (under 5 min),
// short and long pause rewinds in its reader settings, "Use default" following
// Settings; a place the listener chose while paused plays exactly from there.

/// The rule itself is converter-core's (EPUB2MP3_CONVERTER_FFI points at a built converter-ffi).
final _withoutCore = ConverterCoreJson.available
    ? false
    : 'Set EPUB2MP3_CONVERTER_FFI to a built converter-ffi library';

const _options = ResumeRewindOptions(
  options: [0, 5, 10, 15, 30, 60],
  shortDefault: 10,
  longDefault: 30,
  microOptions: [0, 1, 2, 3, 5],
  microDefault: 2,
);

const _locales = [Locale('en'), Locale('pt'), Locale('es')];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime(2026, 12, 7, 9);
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('a book keeps its own rewinds and Use default removes them', () async {
    final books = BookResumeRewinds(prefs);
    await books.set('book-a', RewindLength.short, 60);
    await books.set('book-a', RewindLength.micro, 5);
    expect(books.seconds('book-a', RewindLength.short), 60);
    expect(books.seconds('book-a', RewindLength.micro), 5);
    expect(books.seconds('book-a', RewindLength.long), isNull);
    expect(books.seconds('book-b', RewindLength.short), isNull);
    await books.set('book-a', RewindLength.short, null);
    expect(books.seconds('book-a', RewindLength.short), isNull);
    expect(
      prefs.getKeys().where((key) => key.contains('rewind')),
      everyElement(startsWith('resume:book:book-a:')),
      reason: 'removing a book clears its resume:book: keys',
    );
  });

  test(
    'a paused save at another place marks a move; a heard save clears it',
    () async {
      final store = ResumeStore(prefs);
      await store.saveBookPosition('book', 0, 120, heardAt: t0);
      expect(store.loadBookMovedAfterPause('book'), isFalse);
      await store.saveBookPosition('book', 0, 120.4);
      expect(
        store.loadBookMovedAfterPause('book'),
        isFalse,
        reason: 'same place',
      );
      await store.saveBookPosition('book', 0, 200);
      expect(store.loadBookMovedAfterPause('book'), isTrue);
      await store.saveBookPosition('book', 0, 200);
      expect(
        store.loadBookMovedAfterPause('book'),
        isTrue,
        reason: 'a later save at the new place keeps the move',
      );
      await store.saveBookPosition('book', 0, 210, heardAt: t0);
      expect(store.loadBookMovedAfterPause('book'), isFalse);
      await store.saveBookPosition('book', 1, 210);
      expect(store.loadBookMovedAfterPause('book'), isTrue, reason: 'chapter');
    },
  );

  group('Rewind on resume (converter-core)', skip: _withoutCore, () {
    double rewind(
      String bookId,
      double position,
      Duration pause, {
      int? micro,
      int? short,
      int? long,
    }) => ResumeRewind(preferences: prefs, now: () => t0.add(pause)).seconds(
      bookId,
      position,
      microSeconds: micro,
      shortSeconds: short,
      longSeconds: long,
    );

    test('a book uses its own rewinds; other books follow Settings', () async {
      for (final id in ['book-a', 'book-b']) {
        await ResumeStore(prefs).saveBookPosition(id, 0, 120, heardAt: t0);
      }
      final books = BookResumeRewinds(prefs);
      await books.set('book-a', RewindLength.micro, 5);
      await books.set('book-a', RewindLength.short, 60);
      await books.set('book-a', RewindLength.long, 0);
      const brief = Duration(minutes: 4);
      const short = Duration(minutes: 6);
      const long = Duration(days: 2);
      expect(rewind('book-a', 120, brief, micro: 0), 5);
      expect(rewind('book-b', 120, brief, micro: 0), 0);
      expect(rewind('book-b', 120, brief, micro: 3), 3);
      expect(rewind('book-a', 120, short, short: 15), 60);
      expect(rewind('book-b', 120, short, short: 15), 15);
      expect(rewind('book-a', 120, long, long: 60), 0);
      expect(rewind('book-b', 120, long), 30);
    });

    test('a chosen place plays exactly from there, whatever the pause', () async {
      await ResumeStore(prefs).saveBookPosition('book', 0, 120, heardAt: t0);
      const brief = Duration(minutes: 4);
      expect(rewind('book', 120, brief), 2);
      expect(
        rewind('book', 300, brief),
        0,
        reason: 'moved while paused, not saved yet',
      );
      await ResumeStore(prefs).saveBookPosition('book', 0, 300);
      expect(rewind('book', 300, brief), 0, reason: 'the move was saved');
      expect(
        rewind('book', 300, const Duration(minutes: 6)),
        0,
        reason: 'a short pause after the move plays from the chosen place',
      );
      expect(
        rewind('book', 300, const Duration(days: 3)),
        0,
        reason: 'so does a long one',
      );
    });

    test('the options include the brief pause choices', () {
      final options = ResumeRewindOptions.fromCore()!;
      expect(options.microOptions, [0, 1, 2, 3, 5]);
      expect(options.choices(RewindLength.micro), [0, 1, 2, 3, 5]);
      expect(options.choices(RewindLength.long), [0, 5, 10, 15, 30, 60]);
      expect(options.selected(null, RewindLength.micro), 2);
      expect(options.selected(4, RewindLength.micro), 2);
      expect(options.selected(5, RewindLength.micro), 5);
      expect(options.selected(60, RewindLength.long), 60);
    });
  });

  Future<AppLocalizations> pump(
    WidgetTester tester,
    Widget home, {
    Locale locale = const Locale('en'),
    double height = 1600,
  }) async {
    tester.view.physicalSize = Size(420, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          resumeRewindOptionsProvider.overrideWithValue(_options),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return AppLocalizations.delegate.load(locale);
  }

  for (final locale in _locales) {
    testWidgets(
      'Settings offers the brief-pause rewind in ${locale.languageCode}',
      (tester) async {
        final t = await pump(tester, const SettingsScreen(), locale: locale);
        final micro = find.byKey(const ValueKey('resume-rewind-micro'));
        await tester.scrollUntilVisible(micro, 300);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: micro, matching: find.text(t.resumeRewindMicro)),
          findsOneWidget,
        );
        expect(find.text(t.resumeRewindFooter), findsOneWidget);
        await tester.tap(
          find.descendant(of: micro, matching: find.text('2 s')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('5 s').last);
        await tester.pumpAndSettle();
        expect(MirrorAppSettings(prefs).resumeRewindMicroSeconds, 5);
      },
    );

    testWidgets(
      'the book Aa offers its own rewinds, Use default first, in ${locale.languageCode}',
      (tester) async {
        await prefs.setInt('playbackResumeRewindMicroSeconds', 3);
        final t = await pump(
          tester,
          const ReadingPreferencesScreen(bookId: 'book-a'),
          locale: locale,
        );
        final micro = find.byKey(const ValueKey('reader-resume-rewind-micro'));
        final short = find.byKey(const ValueKey('reader-resume-rewind-short'));
        final long = find.byKey(const ValueKey('reader-resume-rewind-long'));
        await tester.scrollUntilVisible(long, 300);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: micro, matching: find.text(t.resumeRewindMicro)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: micro,
            matching: find.text(t.readerResumeRewindDefault('3 s')),
          ),
          findsOneWidget,
          reason: 'Use default shows the Settings value',
        );
        final shortDefault = t.readerResumeRewindDefault('10 s');
        await tester.tap(
          find.descendant(of: short, matching: find.text(shortDefault)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('60 s').last);
        await tester.pumpAndSettle();
        expect(
          BookResumeRewinds(prefs).seconds('book-a', RewindLength.short),
          60,
        );
        expect(MirrorAppSettings(prefs).resumeRewindShortSeconds, isNull);
        expect(
          find.descendant(of: short, matching: find.text('60 s')),
          findsOneWidget,
        );

        await tester.tap(
          find.descendant(of: short, matching: find.text('60 s')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(shortDefault).last);
        await tester.pumpAndSettle();
        expect(
          BookResumeRewinds(prefs).seconds('book-a', RewindLength.short),
          isNull,
        );
      },
    );
  }

  testWidgets('opened from Settings it has no per-book rewinds', (
    tester,
  ) async {
    await pump(tester, const ReadingPreferencesScreen(), height: 4000);
    expect(find.byKey(const ValueKey('reader-audio-tracking')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('reader-resume-rewind-short')),
      findsNothing,
    );
  });
}
