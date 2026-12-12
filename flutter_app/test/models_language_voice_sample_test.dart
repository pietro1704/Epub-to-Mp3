import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/language_model_resolution.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_app/screens/models_language_screen.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/conversion/voice_audition.dart';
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

  @override
  Future<String?> ttsModelMetadata({
    required String modelId,
    required String root,
  }) async => '{}';
}

Future<List<String>> _pump(WidgetTester t, {required bool online}) async {
  final rendered = <String>[];
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  if (online) {
    await AppSettings(prefs)
        .setTtsPreferences(const TtsPreferences(allowOnlineFallback: true));
  }
  final audition = VoiceAudition(
    render: (options, text, output, cancel) async =>
        rendered.add('$text|$options'),
    play: (_) async {},
    stopPlayback: () async {},
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        embeddedConverterProvider.overrideWithValue(_Converter()),
        ttsModelRootProvider.overrideWith((_) => '/models'),
        systemVoiceLanguagesProvider.overrideWith((_) async => const []),
        voiceAuditionProvider.overrideWithValue(audition),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ModelsLanguageScreen(language: 'pt'),
      ),
    ),
  );
  await t.pumpAndSettle();
  return rendered;
}

void main() {
  testWidgets('the language page shows the catalog model names', (t) async {
    await _pump(t, online: false);

    expect(find.text('Faber'), findsOneWidget);
    expect(find.text('Edge'), findsOneWidget);
    expect(find.text('pt_BR-faber-medium'), findsNothing);
    expect(find.text('edge-pt'), findsNothing);
    expect(find.text('pt_BR-other-medium'), findsOneWidget);
  });

  testWidgets('Piper rows show the licence evidence from the catalog', (
    t,
  ) async {
    await _pump(t, online: false);
    expect(
      find.textContaining('Dataset licence CC BY 4.0 (partial evidence)'),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Model licence LicenseRef-Public-Domain (declared by creator)',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Licence unknown'), findsOneWidget);
  });
  testWidgets('an installed Piper voice has a sample button that plays it', (
    t,
  ) async {
    final rendered = await _pump(t, online: false);
    await t.tap(find.byKey(const ValueKey('voice-sample-pt_BR-faber-medium')));
    await t.pumpAndSettle();
    expect(rendered, hasLength(1));
    expect(rendered.single, contains('amostra da voz'));
    expect(rendered.single, contains('pt_BR-faber-medium'));
  });

  testWidgets(
    'an online voice without consent shows the notice and never renders',
    (t) async {
      final rendered = await _pump(t, online: false);
      await t.tap(find.byKey(const ValueKey('voice-sample-edge-pt')));
      await t.pumpAndSettle();
      expect(rendered, isEmpty);
      expect(
        find.text(
          'Turn on “Allow online fallback” in Settings to use online voices',
        ),
        findsWidgets,
      );
    },
  );

  testWidgets('an online voice renders its sample once consent is on', (
    t,
  ) async {
    final rendered = await _pump(t, online: true);
    await t.tap(find.byKey(const ValueKey('voice-sample-edge-pt')));
    await t.pumpAndSettle();
    expect(rendered, hasLength(1));
  });
}
