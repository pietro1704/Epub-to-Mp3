import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/features/models/model_detail_presentation.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/l10n/app_localizations_en.dart';
import 'package:flutter_app/l10n/app_localizations_pt.dart';
import 'package:flutter_app/models/language_model_resolution.dart';
import 'package:flutter_app/screens/models_language_screen.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/conversion/model_install/model_install_models.dart';
import 'package:flutter_app/features/conversion/model_install/model_install_runner.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _termsFingerprint =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

Map<String, Object?> _modelEntry(
  String id, {
  String installState = 'missing',
  String readinessState = 'not_inspected',
  bool requiresAcceptance = false,
}) => {
  'identity': {
    'provider': 'piper',
    'runtime': 'piper',
    'model_id': id,
    'model_revision': 'r1',
  },
  'compatibility': {
    'runtime_available': true,
    'platforms': ['Linux'],
  },
  'licence': {
    'id': 'CC BY 4.0',
    'validation': 'partial',
    'evidence_url': 'https://example.org/licence',
    'requires_acceptance': requiresAcceptance,
    if (requiresAcceptance) 'terms_fingerprint': _termsFingerprint,
  },
  'distribution': {'installable': true, 'download_bytes': 64000000},
  'installation': {'state': installState},
  'readiness': {'state': readinessState},
  'language_evidence': {
    'routing_tags': ['pt-BR'],
  },
};

class _FakeModelConverter extends UnavailableEmbeddedConverter {
  _FakeModelConverter({
    required this.entries,
    required this.installedIds,
    this.installFailure,
  });

  final List<Map<String, Object?>> entries;
  final Set<String> installedIds;
  final ModelInstallFailure? installFailure;
  final List<String> startedInstalls = [];

  @override
  Future<List<TtsCatalogLanguage>> ttsCatalogLanguages() async => const [
    TtsCatalogLanguage(tag: 'pt', modelCount: 3),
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
    'entries': entries,
  });

  @override
  Future<String?> ttsModelMetadata({
    required String modelId,
    required String root,
  }) async => installedIds.contains(modelId) ? '{}' : null;

  @override
  Stream<ModelInstallEvent> installTtsModelWithProgress({
    required String modelId,
    required String root,
    ModelInstallCancellation? cancellation,
  }) async* {
    startedInstalls.add(modelId);
    if (installFailure != null) {
      yield ModelInstallEvent(
        sequence: 1,
        modelId: modelId,
        stage: ModelInstallStage.failed,
        bytesCompleted: 0,
        bytesTotal: 0,
        failure: installFailure,
      );
      return;
    }
    installedIds.add(modelId);
    yield ModelInstallEvent(
      sequence: 1,
      modelId: modelId,
      stage: ModelInstallStage.completed,
      bytesCompleted: 100,
      bytesTotal: 100,
    );
  }
}

Future<SharedPreferences> _pumpModels(
  WidgetTester tester,
  _FakeModelConverter converter, {
  Map<String, Object> prefsData = const {},
}) async {
  SharedPreferences.setMockInitialValues(prefsData);
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        embeddedConverterProvider.overrideWithValue(converter),
        ttsModelRootProvider.overrideWith((_) => '/models'),
        systemVoiceLanguagesProvider.overrideWith((_) async => const []),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ModelsLanguageScreen(language: 'pt'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return prefs;
}

void main() {
  test('maps installation states and install failures to iPhone 16e strings', () {
    final en = AppLocalizationsEn();
    final pt = AppLocalizationsPt();

    expect(
      modelInstallationStateLabel(en, {
        'installation': {'state': 'corrupted'},
      }),
      'Installation corrupted',
    );
    expect(
      modelInstallationStateLabel(en, {
        'installation': {'state': 'stale_revision'},
      }),
      'Update required',
    );
    expect(
      modelInstallationStateLabel(pt, {
        'installation': {'state': 'corrupted'},
      }),
      'Instalação corrompida',
    );
    expect(
      modelInstallationStateLabel(pt, {
        'installation': {'state': 'stale_revision'},
      }),
      'Atualização necessária',
    );
    expect(
      modelInstallFailureLabel(
        en,
        const ModelInstallFailure(
          kind: 'insufficient_space',
          message: 'disk full',
          requiredBytes: 120000000,
          availableBytes: 40000000,
        ),
      ),
      'Not enough space: 120 MB required, 40 MB available',
    );
    expect(
      modelInstallFailureLabel(
        en,
        const ModelInstallFailure(
          kind: 'verification_failed',
          message: 'bad sha',
        ),
      ),
      'The downloaded model could not be verified',
    );
  });

  testWidgets('renders corrupted and update-required state texts on model rows', (
    tester,
  ) async {
    final converter = _FakeModelConverter(
      entries: [
        _modelEntry('pt_BR-corrupt-medium', installState: 'corrupted'),
        _modelEntry('pt_BR-stale-medium', installState: 'stale_revision'),
      ],
      installedIds: {},
    );
    await _pumpModels(tester, converter);

    expect(find.textContaining('Installation corrupted'), findsOneWidget);
    expect(find.textContaining('Update required'), findsOneWidget);
  });

  testWidgets('shows localized insufficient-space notice when install fails preflight', (
    tester,
  ) async {
    final converter = _FakeModelConverter(
      entries: [_modelEntry('pt_BR-faber-medium')],
      installedIds: {},
      installFailure: const ModelInstallFailure(
        kind: 'insufficient_space',
        message: 'raw error',
        requiredBytes: 120000000,
        availableBytes: 40000000,
      ),
    );
    await _pumpModels(tester, converter);

    await tester.tap(find.byKey(const ValueKey('model-pt-pt_BR-faber-medium')));
    await tester.pumpAndSettle();

    expect(
      find.text('Not enough space: 120 MB required, 40 MB available'),
      findsOneWidget,
    );
  });

  testWidgets('requires accepting model terms before install and allows revoking acceptance', (
    tester,
  ) async {
    final converter = _FakeModelConverter(
      entries: [
        _modelEntry('pt_BR-terms-medium', requiresAcceptance: true),
      ],
      installedIds: {},
    );
    final prefs = await _pumpModels(tester, converter);

    await tester.tap(find.byKey(const ValueKey('model-pt-pt_BR-terms-medium')));
    await tester.pumpAndSettle();

    expect(find.text('Accept model terms'), findsOneWidget);
    expect(
      find.textContaining('Accept the current model terms before installation.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(converter.startedInstalls, isEmpty);

    await tester.tap(find.byKey(const ValueKey('model-pt-pt_BR-terms-medium')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accept terms'));
    await tester.pumpAndSettle();

    expect(converter.startedInstalls, ['pt_BR-terms-medium']);
    final terms = SpeechModelTermsAcceptanceStore(prefs);
    expect(terms.isAccepted('pt_BR-terms-medium', _termsFingerprint), isTrue);

    final revokeButton = find.byKey(
      const ValueKey('model-revoke-terms-pt_BR-terms-medium'),
    );
    expect(revokeButton, findsOneWidget);
    await tester.tap(revokeButton);
    await tester.pumpAndSettle();

    expect(terms.isAccepted('pt_BR-terms-medium', _termsFingerprint), isFalse);
    expect(revokeButton, findsNothing);
  });
}
