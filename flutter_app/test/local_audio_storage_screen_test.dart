import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/settings/local_audio_storage.dart';
import 'package:flutter_app/features/settings/local_audio_storage_screen.dart';
import 'package:flutter_app/features/settings/storage_pressure.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/library/library_screen.dart'
    show libraryStoreProvider;
import 'package:flutter_app/features/conversion/conversion_failure_message.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
  }
}

Future<void> _pumpStorage(
  WidgetTester tester, {
  required LocalAudioStorage storage,
  Locale? locale,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final library = LibraryStore(prefs: prefs);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        libraryStoreProvider.overrideWith((ref) => library),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LocalAudioStorageScreen(storageOverride: storage, embedded: true),
      ),
    ),
  );
  await _pumpUntilFound(
    tester,
    find.byKey(const ValueKey('storage-usage-bar')),
  );
}

void main() {
  testWidgets(
    'shows storage usage bar, breakdown, footer and clears only temporary audio after confirmation',
    (tester) async {
      late Directory root;
      late Directory docs;
      late Directory cache;
      late File downloaded;
      late File temp;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('storage-screen-');
        docs = await Directory('${root.path}/docs').create();
        cache = await Directory('${root.path}/cache').create();
        downloaded = File('${docs.path}/downloads/book-1/ch0.mp3');
        await downloaded.parent.create(recursive: true);
        await downloaded.writeAsBytes(List<int>.filled(1024 * 1024, 7));
        temp = File('${docs.path}/audiobooks/book-2/streaming/ch0/seg.mp3');
        await temp.parent.create(recursive: true);
        await temp.writeAsBytes(List<int>.filled(512 * 1024, 9));
      });
      addTearDown(() async {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      await tester.binding.setSurfaceSize(const Size(500, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final storage = LocalAudioStorage(docs, cache: cache);
      await _pumpStorage(tester, storage: storage);

      final bar = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('storage-usage-bar')),
      );
      expect(bar.value, isNotNull);
      expect(bar.value!, greaterThan(0));
      expect(find.text('Storage used'), findsOneWidget);
      expect(find.text('Downloaded audiobook audio'), findsOneWidget);
      expect(find.text('Temporary generated audio'), findsOneWidget);
      expect(find.text('Total'), findsOneWidget);
      expect(
        find.text(
          'The bar includes offline MP3s and generated TTS cache. The budget is 2 GB by default.',
        ),
        findsOneWidget,
      );

      final clearTemp = find.text('Clear temporary generated audio');
      await tester.tap(clearTemp);
      await tester.pumpAndSettle();

      expect(find.text('Clear temporary audio?'), findsOneWidget);
      expect(
        find.text(
          'Generated audio that was not downloaded will be removed. Downloaded audiobook audio will remain.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Remove'));
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        if (!temp.existsSync()) break;
      }

      expect(temp.existsSync(), isFalse);
      expect(downloaded.existsSync(), isTrue);
    },
  );

  test('detects insufficient storage errors and maps them to the iPhone 16e message', () {
    final t = lookupAppLocalizations(const Locale('en'));
    const enospc = FileSystemException(
      'Write failed',
      '/tmp/out.mp3',
      OSError('No space left on device', 28),
    );
    const winFull = FileSystemException(
      'Write failed',
      'C:\\out.mp3',
      OSError('There is not enough space on the disk', 112),
    );
    final rustStorage = Exception(
      'No space left on device [[error_code_v1]]storage[[/error_code_v1]]',
    );
    expect(
      isInsufficientStorageError(const StoragePressureException()),
      isTrue,
    );
    expect(isInsufficientStorageError(enospc), isTrue);
    expect(isInsufficientStorageError(winFull), isTrue);
    expect(isInsufficientStorageError(rustStorage), isTrue);
    expect(isInsufficientStorageError(Exception('network timeout')), isFalse);
    expect(localizedConversionFailure(t, enospc), t.insufficientStorageMessage);
    expect(
      localizedConversionFailure(t, rustStorage),
      t.insufficientStorageMessage,
    );
  });

  testWidgets(
    'insufficient-storage alert offers Manage book downloads like the iPhone 16e',
    (tester) async {
      var openedStorage = false;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showInsufficientStorageAlert(
                  context,
                  manageDownloadsBuilder: (_) {
                    openedStorage = true;
                    return const Scaffold(body: Text('StorageManagerOpened'));
                  },
                ),
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();

      expect(find.text('Storage is full'), findsOneWidget);
      expect(
        find.text(
          'There is not enough free space to continue creating audio. Manage book downloads to free space; existing downloads will remain until you remove them.',
        ),
        findsOneWidget,
      );
      expect(find.text('Manage book downloads'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);

      await tester.tap(find.text('Manage book downloads'));
      await tester.pumpAndSettle();
      expect(openedStorage, isTrue);
      expect(find.text('StorageManagerOpened'), findsOneWidget);
    },
  );
}
