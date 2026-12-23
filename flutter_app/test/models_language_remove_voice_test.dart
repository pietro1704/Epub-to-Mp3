import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/language_model_resolution.dart';
import 'package:flutter_app/screens/models_language_screen.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> _entry(String provider, String id, {String? name}) => {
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
  if (provider == 'piper')
    'licence': id == 'pt_BR-faber-medium'
        ? {'id': 'CC BY 4.0', 'validation': 'partial'}
        : {'id': 'LicenseRef-Public-Domain', 'validation': 'creator_declared'},
  'distribution': {'installable': true, 'download_bytes': 1000},
  if (name != null) 'presentation': {'model_name': name},
  'language_evidence': {
    'routing_tags': ['pt-BR'],
  },
};

class _Converter extends UnavailableEmbeddedConverter {
  @override
  Future<List<TtsCatalogLanguage>> ttsCatalogLanguages() async => const [
    TtsCatalogLanguage(tag: 'pt', modelCount: 2),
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
      {
        'provider': 'edge',
        'runtime': 'edge',
        'targets': ['linux'],
        'capabilities': {},
      },
    ],
    'entries': [
      _entry('piper', 'pt_BR-faber-medium', name: 'Faber'),
      _entry('piper', 'pt_BR-other-medium'),
      {..._entry('piper', 'pt_BR-unknown-medium'), 'licence': null},
      _entry('edge', 'edge-pt', name: 'Edge'),
    ],
  });

  final removed = <String>[];

  @override
  Future<bool> removeTtsModel({
    required String modelId,
    required String root,
  }) async {
    removed.add('$modelId@$root');
    return true;
  }

  @override
  Future<String?> ttsModelMetadata({
    required String modelId,
    required String root,
  }) async => '{}';
}

Future<(_Converter, SharedPreferences)> _pump(WidgetTester t) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final converter = _Converter();
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        embeddedConverterProvider.overrideWithValue(converter),
        ttsModelRootProvider.overrideWith((_) => '/models'),
        systemVoiceLanguagesProvider.overrideWith((_) async => const []),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ModelsLanguageScreen(language: 'pt'),
      ),
    ),
  );
  await t.pumpAndSettle();
  return (converter, prefs);
}

// The iPhone 16e offers Remove on an installed Piper voice, after a confirmation.
void main() {
  testWidgets('Remove on an installed Piper voice asks, then removes only it', (
    t,
  ) async {
    final (converter, _) = await _pump(t);
    await t.tap(find.byKey(const ValueKey('voice-actions-pt_BR-faber-medium')));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    expect(
      converter.removed,
      isEmpty,
      reason: 'nothing before the confirmation',
    );
    expect(find.text('Remove Faber?'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Remove'));
    await t.pumpAndSettle();
    expect(converter.removed, ['pt_BR-faber-medium@/models']);
  });

  testWidgets('cancelling the confirmation removes nothing', (t) async {
    final (converter, _) = await _pump(t);
    await t.tap(find.byKey(const ValueKey('voice-actions-pt_BR-faber-medium')));
    await t.pumpAndSettle();
    await t.tap(find.text('Remove'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TextButton, 'Cancel'));
    await t.pumpAndSettle();
    expect(converter.removed, isEmpty);
  });

  testWidgets('an online voice has no Remove', (t) async {
    await _pump(t);
    expect(find.byKey(const ValueKey('voice-actions-edge-pt')), findsNothing);
  });
}
