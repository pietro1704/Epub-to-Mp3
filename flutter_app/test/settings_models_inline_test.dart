import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/language_model_choices.dart';
import 'package:flutter_app/models/language_model_resolution.dart';
import 'package:flutter_app/models/language_order.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_app/screens/models_language_screen.dart';
import 'package:flutter_app/screens/models_languages_screen.dart';
import 'package:flutter_app/screens/models_screen.dart';
import 'package:flutter_app/features/settings/settings_screen.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> _entry(String provider, String id, List<String> tags) => {
  'identity': {
    'provider': provider,
    'runtime': provider,
    'model_id': id,
    'model_revision': 'r1',
  },
  'compatibility': {
    'runtime_available': true,
    'platforms': ['Linux'],
  },
  'distribution': {'installable': true, 'download_bytes': 1000},
  'language_evidence': {'routing_tags': tags},
};

class _InlineModelsConverter extends UnavailableEmbeddedConverter {
  @override
  Future<List<TtsCatalogLanguage>> ttsCatalogLanguages() async => const [
    TtsCatalogLanguage(tag: 'pt', modelCount: 1),
    TtsCatalogLanguage(tag: 'en', modelCount: 1),
  ];

  @override
  Future<String> ttsModels() async => jsonEncode({
    'schema_version': 3,
    'providers': [
      {
        'provider': 'piper',
        'runtime': 'piper',
        'targets': ['linux'],
        'capabilities': {},
      },
    ],
    'entries': [
      _entry('piper', 'pt_BR-faber-medium', ['pt-BR']),
      _entry('piper', 'en_US-lessac-medium', ['en-US']),
    ],
  });

  @override
  Future<String?> ttsModelMetadata({
    required String modelId,
    required String root,
  }) async => modelId == 'pt_BR-faber-medium' ? '{}' : null;

  @override
  Future<LanguageModelResolution> resolveLanguageModel(
    LanguageModelRequest request,
  ) async {
    final base = LanguageModelChoices.baseLanguage(request.bookLanguage);
    if (base == 'pt') {
      return const LanguageModelResolution(
        bookLanguage: 'pt',
        status: LanguageModelStatus.selected,
        selection: TtsSelection(engine: 'piper', modelId: 'pt_BR-faber-medium'),
        source: 'automatic',
      );
    }
    return LanguageModelResolution(
      bookLanguage: base,
      status: LanguageModelStatus.missingModel,
    );
  }
}

Future<void> _pumpSettings(WidgetTester tester, Size size) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        embeddedConverterProvider.overrideWithValue(_InlineModelsConverter()),
        ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
        systemVoiceLanguagesProvider.overrideWith((_) async => const <String>[]),
        systemLocalesProvider.overrideWithValue(const [Locale('pt', 'BR'), Locale('en', 'US')]),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'wide Settings (>= 960 dp) embeds Models in the left column with nested navigation and keeps the row below 960',
    (tester) async {
      await _pumpSettings(tester, const Size(1200, 1400));

      expect(
        find.byKey(const ValueKey('settings-models-row')),
        findsNothing,
        reason: 'Wide Settings must not leave a lone Models row over an empty left column',
      );
      final fallback = find.byKey(const ValueKey('tts-automatic-system-fallback'));
      final languagesRow = find.byKey(const ValueKey('models-languages-row'));
      final readerTracking = find.byKey(const ValueKey('settings-audio-tracking'));

      expect(fallback, findsOneWidget);
      expect(languagesRow, findsOneWidget);
      expect(find.byKey(const ValueKey('models-language-pt')), findsOneWidget);
      expect(readerTracking, findsOneWidget);

      expect(
        tester.getTopRight(fallback).dx,
        lessThan(tester.getTopLeft(readerTracking).dx),
        reason: 'Models content stays in the left column while preferences stay on the right',
      );

      // Opening All languages and a language page stays inside the left column.
      await tester.ensureVisible(languagesRow);
      await tester.tap(languagesRow);
      await tester.pumpAndSettle();

      expect(find.byType(ModelsLanguagesScreen), findsOneWidget);
      expect(
        readerTracking,
        findsOneWidget,
        reason: 'Opening All languages keeps the preferences column visible on the right',
      );
      final ptRow = find.byKey(const ValueKey('language-pt'));
      expect(ptRow, findsOneWidget);
      expect(
        tester.getTopRight(ptRow).dx,
        lessThan(tester.getTopLeft(readerTracking).dx),
      );

      await tester.tap(ptRow);
      await tester.pumpAndSettle();

      expect(find.byType(ModelsLanguageScreen), findsOneWidget);
      final automaticRow = find.byKey(const ValueKey('model-pt-automatic'));
      expect(automaticRow, findsOneWidget);
      expect(
        readerTracking,
        findsOneWidget,
        reason: 'Opening a language page keeps the preferences column visible on the right',
      );
      expect(
        tester.getTopRight(automaticRow).dx,
        lessThan(tester.getTopLeft(readerTracking).dx),
      );

      // Updating a right-column preference preserves the left column's nested route.
      await tester.ensureVisible(readerTracking);
      await tester.tap(readerTracking);
      await tester.pumpAndSettle();
      expect(find.byType(ModelsLanguageScreen), findsOneWidget);
      expect(automaticRow, findsOneWidget);

      // Navigating back unwinds only the left column's nested route stack.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ModelsLanguagesScreen), findsOneWidget);
      expect(readerTracking, findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(fallback, findsOneWidget);
      expect(readerTracking, findsOneWidget);

      // Tapping a language row directly from the inline Models root also stays in the left column.
      final directPtRow = find.byKey(const ValueKey('models-language-pt'));
      await tester.ensureVisible(directPtRow);
      await tester.tap(directPtRow);
      await tester.pumpAndSettle();
      expect(find.byType(ModelsLanguageScreen), findsOneWidget);
      expect(readerTracking, findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(fallback, findsOneWidget);

      // Resizing below 960 dp restores the single Models disclosure row.
      await tester.binding.setSurfaceSize(const Size(900, 800));
      await tester.pumpAndSettle();

      final modelsRow = find.byKey(const ValueKey('settings-models-row'));
      expect(modelsRow, findsOneWidget);
      expect(fallback, findsNothing);

      await tester.tap(modelsRow);
      await tester.pumpAndSettle();
      expect(find.byType(ModelsScreen), findsOneWidget);
      expect(readerTracking, findsNothing);
    },
  );
}
