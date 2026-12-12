import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_app/models/tts_catalog.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/features/settings/local_audio_storage.dart';
import 'package:flutter_app/screens/models_screen.dart';
import 'package:flutter_app/features/settings/settings_screen.dart';
import 'package:flutter_app/services/latency_observation.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DiagnosticFilePicker extends FilePickerPlatform {
  String? savedName;
  String? savedMimeType;
  Uint8List? savedBytes;
  Uri? destination = Uri.file('/tmp/performance-diagnostics.json');
  Object? failure;
  Future<Uri?>? pendingDestination;
  int saveCalls = 0;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    saveCalls++;
    savedName = fileName;
    savedMimeType = mimeType;
    savedBytes = bytes;
    if (failure case final error?) throw error;
    if (pendingDestination case final pending?) return pending;
    return destination;
  }
}

_DiagnosticFilePicker _installDiagnosticFilePicker() {
  final previous = FilePickerPlatform.instance;
  final picker = _DiagnosticFilePicker();
  FilePickerPlatform.instance = picker;
  addTearDown(() => FilePickerPlatform.instance = previous);
  return picker;
}

Future<void> _pump(
  WidgetTester t, {
  Map<String, Object> prefsData = const {},
  Locale? locale,
  TtsCatalog? catalog,
  bool models = false,
  LocalAudioStorage? storage,
}) async {
  SharedPreferences.setMockInitialValues(prefsData);
  final prefs = await SharedPreferences.getInstance();
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        if (catalog != null) ttsCatalogProvider.overrideWith((ref) => catalog),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: models
            ? const ModelsScreen()
            : SettingsScreen(storageOverride: storage),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  group('SettingsScreen M3', () {
    const desktopHosts = {
      TargetPlatform.linux: 'Linux',
      TargetPlatform.windows: 'Windows',
    };
    testWidgets(
      'has no playback rate or words-per-minute slider (iPhone has none)',
      (t) async {
        await _pump(t);
        expect(find.text('Audio playback rate'), findsNothing);
        expect(find.text('Words per minute'), findsNothing);
        expect(find.byType(Slider), findsNothing);
        expect(find.text('Skip forward'), findsWidgets);
      },
    );

    testWidgets(
      'Settings lists storage usage rows and the bundle identifier like the iPhone',
      (t) async {
        await t.binding.setSurfaceSize(const Size(500, 4000));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final root = Directory.systemTemp.createTempSync('settings-storage-');
        addTearDown(() => root.deleteSync(recursive: true));
        await _pump(t, storage: LocalAudioStorage(root));
        for (var i = 0; i < 40; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await t.pump();
          if (find.text('Total').evaluate().isNotEmpty) break;
        }
        expect(find.text('Downloaded audiobook audio'), findsOneWidget);
        expect(find.text('Temporary generated audio'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);
        expect(find.text('Clear temporary generated audio'), findsOneWidget);
        expect(find.text('Bundle identifier'), findsOneWidget);
        expect(find.text('com.pietrocode.epubtomp3'), findsOneWidget);
      },
    );

    testWidgets('Advanced exports only anonymous performance observations', (
      t,
    ) async {
      final picker = _installDiagnosticFilePicker();
      final id = latencyObservations.begin(
        LatencyJourneyKind.readerOpen,
        LatencyTransition.interactionRequested,
        documentKind: LatencyDocumentKind.selectableTextPdf,
        cacheClass: LatencyCacheClass.preparedDisk,
      );
      latencyObservations.record(id, LatencyTransition.readerUsable);
      latencyObservations.finish(id);
      await _pump(t);

      expect(picker.savedBytes, isNull);
      final row = find.text('Export performance diagnostics');
      await t.scrollUntilVisible(row, 200);
      // Built in the cache extent is not on screen: bring the row fully into view.
      await t.ensureVisible(row);
      await t.pumpAndSettle();
      expect(find.text('Advanced'), findsOneWidget);
      await t.tap(row);
      await t.pumpAndSettle();

      expect(picker.savedName, 'performance-diagnostics.json');
      expect(picker.savedMimeType, 'application/json');
      final report =
          jsonDecode(utf8.decode(picker.savedBytes!)) as List<dynamic>;
      final journey = report.cast<Map<String, dynamic>>().firstWhere(
        (journey) => journey['id'] == id,
      );
      expect(journey, {
        'id': id,
        'kind': 'book_open',
        'documentKind': 'selectable_text_pdf',
        'cacheClass': 'prepared_disk',
        'records': [
          {'transition': 'open_requested', 'elapsedNanoseconds': 0},
          {
            'transition': 'readable_content',
            'elapsedNanoseconds': isNonNegative,
          },
        ],
      });
    });

    testWidgets('cancelled export stays silent and errors allow a retry', (
      t,
    ) async {
      final saveDialog = Completer<Uri?>();
      final picker = _installDiagnosticFilePicker()
        ..pendingDestination = saveDialog.future;
      await _pump(t);
      final row = find.text('Export performance diagnostics');
      await t.scrollUntilVisible(row, 200);
      await t.tap(row);
      await t.pump();
      await t.tap(row);
      await t.pump();
      expect(picker.saveCalls, 1);
      saveDialog.complete(null);
      picker.pendingDestination = null;
      await t.pumpAndSettle();
      const error = 'Performance diagnostics could not be exported.';
      expect(find.text(error), findsNothing);

      picker.failure = const FileSystemException('could not save');
      await t.tap(row);
      await t.pumpAndSettle();
      expect(find.text(error), findsOneWidget);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();

      picker.failure = null;
      picker.destination = Uri.file('/tmp/retry.json');
      picker.savedBytes = null;
      await t.tap(row);
      await t.pumpAndSettle();
      expect(picker.savedBytes, isNotNull);
      expect(find.text(error), findsNothing);
    });

    testWidgets('labels the desktop host in About', (t) async {
      await _pump(t);
      await t.scrollUntilVisible(find.text('Platform'), 250);
      expect(find.text(desktopHosts[defaultTargetPlatform]!), findsOneWidget);
    }, variant: TargetPlatformVariant(desktopHosts.keys.toSet()));

    for (final item in [
      ('pt', 'Voz de cada idioma', 'Permitir reserva online'),
      ('es', 'Voz para cada idioma', 'Permitir respaldo en línea'),
    ]) {
      testWidgets('the fallback controls use ${item.$1} localization', (
        t,
      ) async {
        await _pump(t, models: true, locale: Locale(item.$1));
        await t.scrollUntilVisible(
          find.text(item.$2),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text(item.$2), findsOneWidget);
        expect(find.text(item.$3), findsOneWidget);
        expect(find.text('Fallback voices'), findsNothing);
      });
    }

    testWidgets(
      'the online fallback needs the user to turn it on, and turning it off clears an Edge reserve',
      (t) async {
        await _pump(
          t,
          models: true,
          prefsData: {
            'ttsPreferences': jsonEncode(
              const TtsPreferences(
                primary: TtsSelection.automaticPiper,
                secondary: TtsSelection.edge,
                allowOnlineFallback: true,
              ).toJson(),
            ),
          },
        );
        final prefs = await SharedPreferences.getInstance();
        expect(AppSettings(prefs).ttsPreferences.allowOnlineFallback, true);
        final online = find.text('Allow online fallback');
        await t.scrollUntilVisible(
          online,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await t.ensureVisible(online);
        await t.pumpAndSettle();
        await t.tap(online);
        await t.pumpAndSettle();
        expect(AppSettings(prefs).ttsPreferences.allowOnlineFallback, false);
        expect(AppSettings(prefs).ttsPreferences.secondary, isNull);
      },
    );

    testWidgets(
      'sections follow the iPhone order, with the playback footer and the GitHub row',
      (t) async {
        t.view.physicalSize = const Size(600, 4000);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await _pump(t);
        // SettingsSection.swift: audio engine, playback, reader, storage, about.
        final playback = t.getTopLeft(find.text('Playback')).dy;
        expect(playback, lessThan(t.getTopLeft(find.text('Reader')).dy));
        expect(
          find.text(
            'These intervals apply to the mini player, the full player and the system media controls.',
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('settings-github-row')),
          findsOneWidget,
        );
        expect(find.text('Project on GitHub'), findsOneWidget);
      },
    );

    testWidgets('shows top section headers', (t) async {
      await _pump(t);

      expect(find.text('Remote backend'), findsNothing);
      await t.scrollUntilVisible(
        find.text('Reader'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Reader'), findsOneWidget);
    });

    testWidgets('playback section visible after scroll', (t) async {
      await _pump(t);
      await t.scrollUntilVisible(
        find.text('Playback'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();

      expect(find.text('Playback'), findsOneWidget);
    });

    testWidgets('about section visible after scroll', (t) async {
      await _pump(t);
      await t.scrollUntilVisible(
        find.text('About'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();

      expect(find.text('About'), findsOneWidget);
      expect(find.text('Platform'), findsOneWidget);
      expect(find.text('Android'), findsOneWidget);
    });

    testWidgets('settings keeps a single Models row, no voice dropdowns', (
      t,
    ) async {
      await _pump(t);

      expect(find.byKey(const ValueKey('settings-models-row')), findsOneWidget);
      expect(find.text('Voice engine'), findsNothing);
      expect(find.text('Secondary voice'), findsNothing);
    });

    // A8 parity: the 16e Settings reader rows end with Auto-scroll and
    // Follow spoken text (ReaderSettingsRows.swift:53-73), two separate switches.
    testWidgets(
      'reader section offers follow spoken text next to auto-scroll',
      (t) async {
        await _pump(t);
        final row = find.byKey(const ValueKey('settings-audio-tracking'));
        await t.scrollUntilVisible(
          row,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Follow spoken text'), findsOneWidget);
        expect(find.text('Auto-scroll'), findsOneWidget);
        expect(t.widget<SwitchListTile>(row).value, isTrue);
      },
    );

    testWidgets(
      'reader section is one row that opens the reading preferences (default for all books)',
      (t) async {
        await _pump(t);
        final row = find.byKey(
          const ValueKey('settings-reading-preferences-row'),
        );
        await t.scrollUntilVisible(
          row,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.text('Default for all books'),
          ),
          findsOneWidget,
        );
        // The appearance controls no longer repeat inline.
        expect(find.text('Line spacing'), findsNothing);
        await t.tap(row);
        await t.pumpAndSettle();
        expect(find.text('Reader'), findsWidgets);
        expect(find.text('Font'), findsOneWidget);
        expect(find.text('Theme'), findsOneWidget);
        expect(find.text('Layout'), findsOneWidget);
        await t.scrollUntilVisible(
          find.text('Line spacing'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Line spacing'), findsOneWidget);
      },
    );

    testWidgets('auto-scroll toggle present', (t) async {
      await _pump(t);
      await t.scrollUntilVisible(
        find.text('Auto-scroll'),
        200,
        scrollable: find.byType(Scrollable).first,
      );

      expect(find.text('Auto-scroll'), findsOneWidget);
    });
  });
}
