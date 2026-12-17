import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_app/features/conversion/convert_screen.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/conversion/local_conversion_job.dart';
import 'package:flutter_app/features/library/storage/library_store.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'a manual conversion of a file the library already holds is filed under that book',
    (tester) async {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const native = MethodChannel(AndroidEmbeddedConverter.channelName);
      const voice = MethodChannel('epub_to_mp3/platform_voice');
      final messenger = tester.binding.defaultBinaryMessenger;
      late Directory directory;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('manual-book-id-');
      });
      messenger.setMockMethodCallHandler(paths, (call) async {
        if (call.method == 'getApplicationDocumentsDirectory') {
          return '${directory.path}/documents';
        }
        if (call.method == 'getApplicationSupportDirectory') {
          return '${directory.path}/support';
        }
        throw StateError('Unexpected path lookup: ${call.method}');
      });
      messenger.setMockMethodCallHandler(voice, (_) async => null);
      messenger.setMockMethodCallHandler(native, (call) async {
        if (call.method == 'ttsModels') return null;
        if (call.method == 'status') return {'engineReady': true};
        final arguments = Map<String, dynamic>.from(call.arguments as Map);
        final root = arguments['outputPath'] as String;
        final jobDirectory = Directory('$root/embedded-1')
          ..createSync(recursive: true);
        File('${jobDirectory.path}/c.mp3').writeAsStringSync('audio');
        return jsonEncode({
          'audioPath': '${jobDirectory.path}/c.mp3',
          'manifest': {
            'jobId': 'embedded-1',
            'title': 'Book',
            'usedSelections': [TtsSelection.faber.toJson()],
            'chapters': [
              {'sourceIndex': 4, 'title': 'Chapter 5', 'filename': 'c.mp3'},
            ],
          },
        });
      });
      try {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        late String libraryId;
        late String picked;
        await tester.runAsync(() async {
          // The library holds the book at one path; the Convert tab picks a copy of the same bytes.
          final held = File('${directory.path}/held.epub')
            ..writeAsStringSync('same bytes');
          picked = (File(
            '${directory.path}/picked-copy.epub',
          )..writeAsStringSync('same bytes')).path;
          final seed = LibraryStore(
            prefs: prefs,
            metadataReader: (_) async => const EpubMetadata(title: 'Book'),
          );
          libraryId = (await seed.importBook(held.path)).id;
          seed.dispose();
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPrefsProvider.overrideWithValue(prefs),
              embeddedConverterProvider.overrideWithValue(
                AndroidEmbeddedConverter(),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: ConvertScreen(initialFilePath: picked),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Start conversion'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Start conversion'));
        // Hashing the picked file is real file I/O, which fake time does not advance.
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();
        final history = await LocalConversionJobStore(prefs).loadHistory();
        expect(history.jobs.single.bookId, libraryId);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        messenger.setMockMethodCallHandler(native, null);
        messenger.setMockMethodCallHandler(voice, null);
        messenger.setMockMethodCallHandler(paths, null);
        debugDefaultTargetPlatformOverride = previousPlatform;
        await tester.runAsync(() => directory.delete(recursive: true));
      }
    },
  );
}
