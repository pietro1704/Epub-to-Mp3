import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/language_model_choices.dart';
import 'package:flutter_app/models/language_model_resolution.dart';
import 'package:flutter_app/models/language_order.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_app/screens/models_languages_screen.dart';
import 'package:flutter_app/screens/models_screen.dart';
import 'package:flutter_app/features/settings/settings_screen.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/conversion/model_install/model_install_models.dart';
import 'package:flutter_app/features/conversion/model_install/model_install_runner.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_app/features/reader/reader_narration_menu.dart'
    show installedNarrationModelIdsProvider;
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

String _catalog() => jsonEncode({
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
    _entry('piper', 'pt_BR-faber-medium', ['pt-BR']),
    _entry('piper', 'pt_PT-tugao-medium', ['pt-PT']),
    _entry('piper', 'en_US-lessac-medium', ['en-US']),
    _entry('edge', 'edge-pt', ['pt-BR']),
  ],
});

class _ModelsConverter extends UnavailableEmbeddedConverter {
  _ModelsConverter({Set<String> installed = const {'pt_BR-faber-medium'}})
    : installed = {...installed};
  final Set<String> installed;
  final installs = <String>[];
  StreamController<ModelInstallEvent>? events;

  @override
  Future<List<TtsCatalogLanguage>> ttsCatalogLanguages() async => const [
    TtsCatalogLanguage(tag: 'en', modelCount: 1),
    TtsCatalogLanguage(tag: 'pt', modelCount: 3),
  ];

  @override
  Future<String> ttsModels() async => _catalog();

  /// Stands in for Rust's resolver (`converter_tts_resolve_language_model_json_v1`, covered by
  /// desktop_language_model_ffi_integration_test): the language's choice, else an installed
  /// model of it, else the system voice when allowed, else nothing.
  @override
  Future<LanguageModelResolution> resolveLanguageModel(
    LanguageModelRequest request,
  ) async {
    final base = LanguageModelChoices.baseLanguage(request.bookLanguage);
    final choice = request.perLanguageChoices[base];
    if (choice != null) {
      return LanguageModelResolution(
        bookLanguage: base,
        status: LanguageModelStatus.selected,
        selection: choice,
        source: 'per_language_choice',
      );
    }
    for (final id in request.installedModelIds) {
      if (LanguageModelChoices.baseLanguage(id.split('-').first.replaceAll('_', '-')) == base) {
        return LanguageModelResolution(
          bookLanguage: base,
          status: LanguageModelStatus.selected,
          selection: TtsSelection(engine: 'piper', modelId: id),
          source: 'automatic',
        );
      }
    }
    if (request.allowAutomaticSystemVoiceFallback &&
        request.systemVoices.any((v) => LanguageModelChoices.baseLanguage(v) == base)) {
      return LanguageModelResolution(
        bookLanguage: base,
        status: LanguageModelStatus.systemFallback,
        selection: TtsSelection.system,
        source: 'system_fallback',
      );
    }
    return LanguageModelResolution(bookLanguage: base, status: LanguageModelStatus.missingModel);
  }

  @override
  Future<String?> ttsModelMetadata({
    required String modelId,
    required String root,
  }) async => installed.contains(modelId) ? '{}' : null;

  @override
  Stream<ModelInstallEvent> installTtsModelWithProgress({
    required String modelId,
    required String root,
    ModelInstallCancellation? cancellation,
  }) {
    installs.add(modelId);
    events = StreamController<ModelInstallEvent>();
    return events!.stream;
  }
}

ModelInstallEvent _event(
  ModelInstallStage stage,
  int done, [
  ModelInstallFailure? failure,
]) => ModelInstallEvent(
  sequence: done,
  modelId: 'm',
  stage: stage,
  bytesCompleted: done,
  bytesTotal: 100,
  failure: failure,
);

Future<(_ModelsConverter, SharedPreferences)> _pump(
  WidgetTester tester, {
  _ModelsConverter? converter,
  Map<String, Object> prefsData = const {},
  List<String> systemVoices = const [],
}) async {
  SharedPreferences.setMockInitialValues(prefsData);
  final prefs = await SharedPreferences.getInstance();
  final fake = converter ?? _ModelsConverter();
  addTearDown(() {
    final controller = fake.events;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  });
  // The screen now also hosts the narration settings, so it needs room.
  tester.view.physicalSize = const Size(1000, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        embeddedConverterProvider.overrideWithValue(fake),
        ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
        systemVoiceLanguagesProvider.overrideWith((_) async => systemVoices),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ModelsScreen(),
      ),
    ),
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  // The languages live on their own route, opened from the Models screen (a second pump over
  // the same navigator finds the route already open).
  final row = find.byKey(const ValueKey('models-languages-row'));
  if (row.evaluate().isNotEmpty) {
    await tester.tap(row);
  }
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return (fake, prefs);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

LanguageModelChoices _stored(SharedPreferences prefs) =>
    LanguageModelChoices.parse(
      prefs.getString(LanguageModelChoices.storageKey),
    );

void main() {
  testWidgets(
    'lists the catalog languages by their own name, automatic by default',
    (tester) async {
      await _pump(tester);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Português'), findsOneWidget);
      expect(find.textContaining('Automatic · 3 models'), findsOneWidget);
      expect(find.textContaining('Automatic · 1 model'), findsOneWidget);
    },
  );

  testWidgets(
    'opening on a language scrolls it into view (A8: the section was far below the narration controls)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fake = _ModelsConverter();
      tester.view.physicalSize = const Size(400, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            embeddedConverterProvider.overrideWithValue(fake),
            ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
            systemVoiceLanguagesProvider.overrideWith((_) async => const <String>[]),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ModelsScreen(initialLanguage: 'pt'),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final tile = find.byKey(const ValueKey('model-pt-automatic'));
      expect(tile, findsOneWidget, reason: 'the requested language page is open');
      final rect = tester.getRect(tile);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(
        rect.top,
        lessThan(700),
        reason: 'and inside the viewport, not below the narration section',
      );
    },
  );

  testWidgets('an installed model is chosen with one tap and persisted', (
    tester,
  ) async {
    final (_, prefs) = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('language-pt')));
    await _settle(tester);
    // Only models that serve Portuguese are listed under it.
    expect(
      find.byKey(const ValueKey('model-pt-pt_BR-faber-medium')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('model-pt-en_US-lessac-medium')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('model-pt-pt_BR-faber-medium')));
    await _settle(tester);
    expect(_stored(prefs).choiceFor('pt')?.modelId, 'pt_BR-faber-medium');
    await tester.pageBack();
    await _settle(tester);
    expect(
      find.textContaining('pt_BR-faber-medium · 3 models'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('language-pt')));
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('model-pt-automatic')));
    await _settle(tester);
    expect(
      _stored(prefs).choiceFor('pt'),
      isNull,
      reason: 'Automatic clears the choice',
    );
  });

  testWidgets(
    'tapping a model that is not installed downloads it with progress, then chooses it',
    (tester) async {
      final (converter, prefs) = await _pump(tester);
      await tester.tap(find.byKey(const ValueKey('language-pt')));
      await _settle(tester);
      await tester.tap(
        find.byKey(const ValueKey('model-pt-pt_PT-tugao-medium')),
      );
      await tester.pump();
      expect(converter.installs, ['pt_PT-tugao-medium']);
      final bar = find.byKey(
        const ValueKey('models-progress-pt_PT-tugao-medium'),
      );
      expect(bar, findsOneWidget);
      expect(
        _stored(prefs).choiceFor('pt'),
        isNull,
        reason: 'not chosen until installed',
      );

      converter.events!.add(_event(ModelInstallStage.downloading, 40));
      await tester.pump();
      expect(tester.widget<LinearProgressIndicator>(bar).value, 0.4);

      converter.installed.add('pt_PT-tugao-medium');
      converter.events!.add(_event(ModelInstallStage.completed, 100));
      unawaited(converter.events!.close());
      await _settle(tester);
      expect(bar, findsNothing);
      expect(_stored(prefs).choiceFor('pt')?.modelId, 'pt_PT-tugao-medium');
    },
  );

  testWidgets(
    'a finished install updates the installed list the playback resolver reads (A8: stale "no model" alert)',
    (tester) async {
      final (converter, _) = await _pump(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ModelsLanguagesScreen)),
      );
      // The reader menu keeps this provider alive while a book is open.
      final subscription = container.listen(
        installedNarrationModelIdsProvider,
        (_, _) {},
      );
      addTearDown(subscription.close);
      Future<Set<String>> installed() async => (await tester.runAsync(
        () => container.read(installedNarrationModelIdsProvider.future),
      ))!;
      expect(await installed(), isNot(contains('pt_PT-tugao-medium')));

      await tester.tap(find.byKey(const ValueKey('language-pt')));
      await _settle(tester);
      await tester.tap(
        find.byKey(const ValueKey('model-pt-pt_PT-tugao-medium')),
      );
      await tester.pump();
      converter.installed.add('pt_PT-tugao-medium');
      converter.events!.add(_event(ModelInstallStage.completed, 100));
      unawaited(converter.events!.close());
      await _settle(tester);

      expect(await installed(), contains('pt_PT-tugao-medium'));
    },
  );

  testWidgets('cancelling a download leaves the choice untouched', (
    tester,
  ) async {
    final (converter, prefs) = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('language-pt')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('model-pt-pt_PT-tugao-medium')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('models-cancel-pt_PT-tugao-medium')),
    );
    converter.events!.add(_event(ModelInstallStage.cancelled, 10));
    unawaited(converter.events!.close());
    await _settle(tester);
    expect(
      find.byKey(const ValueKey('models-progress-pt_PT-tugao-medium')),
      findsNothing,
    );
    expect(_stored(prefs).choiceFor('pt'), isNull);
  });

  testWidgets('a failed download shows why and chooses nothing', (
    tester,
  ) async {
    final (converter, prefs) = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('language-pt')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('model-pt-pt_PT-tugao-medium')));
    await tester.pump();
    converter.events!.add(
      _event(
        ModelInstallStage.failed,
        0,
        const ModelInstallFailure(
          kind: 'insufficient_space',
          message: 'Not enough free space',
        ),
      ),
    );
    unawaited(converter.events!.close());
    await _settle(tester);
    expect(find.byKey(const ValueKey('models-error')), findsOneWidget);
    expect(find.text('Not enough free space'), findsOneWidget);
    expect(_stored(prefs).choiceFor('pt'), isNull);
  });

  testWidgets('online voices are dimmed without consent and usable with it', (
    tester,
  ) async {
    final (converter, prefs) = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('language-pt')));
    await _settle(tester);
    final online = find.byKey(const ValueKey('model-pt-edge-pt'));
    expect(find.text('Edge (online)'), findsOneWidget);
    expect(find.textContaining('Allow online fallback'), findsWidgets);
    await tester.tap(online);
    await _settle(tester);
    expect(
      _stored(prefs).choiceFor('pt'),
      isNull,
      reason: 'no consent, no choice',
    );
    expect(converter.installs, isEmpty);

    // With consent saved, Edge is selectable and needs no download.
    const preferences = TtsPreferences(
      primary: TtsSelection.faber,
      secondary: TtsSelection(engine: 'system'),
      allowOnlineFallback: true,
    );
    await tester.pumpWidget(const SizedBox());
    final (_, prefs2) = await _pump(
      tester,
      prefsData: {'ttsPreferences': jsonEncode(preferences.toJson())},
    );
    await tester.tap(find.byKey(const ValueKey('language-pt')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('model-pt-edge-pt')));
    await _settle(tester);
    expect(_stored(prefs2).choiceFor('pt')?.engine, 'edge');
  });

  testWidgets('a stored choice is shown as selected after relaunch', (
    tester,
  ) async {
    const stored = LanguageModelChoices({
      'en': TtsSelection(engine: 'piper', modelId: 'en_US-lessac-medium'),
    });
    await _pump(
      tester,
      prefsData: {LanguageModelChoices.storageKey: stored.encode()},
    );
    expect(
      find.textContaining('en_US-lessac-medium · 1 model'),
      findsOneWidget,
    );
  });

  testWidgets('the root lists a row per language with its voice, and a language page with the sections', (tester) async {
    await _pump(tester);
    await tester.pageBack();
    await _settle(tester);
    // Portuguese has an installed model: it has a row with the voice that will play it.
    final row = find.byKey(const ValueKey('models-language-pt'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('pt_BR-faber-medium')), findsOneWidget);
    expect(find.text('Voice for each language'), findsOneWidget);
    await tester.tap(row);
    await _settle(tester);
    // The page: Automatic first, then the Piper models of this device, then Edge (online).
    expect(find.byKey(const ValueKey('model-pt-automatic')), findsOneWidget);
    expect(find.text('Piper (on this device)'), findsOneWidget);
    expect(find.text('Edge (online)'), findsOneWidget);
    expect(find.text('System'), findsNothing, reason: 'this platform has no system voice for Portuguese');
    expect(find.textContaining('MB'), findsWidgets, reason: 'the size is a subtitle of each model');
  });

testWidgets('each language row shows the voice Rust resolves for it, as on the iPhone', (tester) async {
  // ModelsByLanguageModel.rootDetail: the selected voice, "System" for the system fallback,
  // "No voice installed" when nothing reads the language.
  String detail(String language) {
    final tile = tester.widget<ListTile>(find.byKey(ValueKey('models-language-$language')));
    return (tile.subtitle! as Text).data!;
  }

  await _pump(tester, systemVoices: const ['en-US']);
  await tester.pageBack();
  await _settle(tester);
  expect(detail('pt'), 'pt_BR-faber-medium');
  expect(detail('en'), 'System');

  await tester.pumpWidget(const SizedBox());
  await _pump(tester);
  await tester.pageBack();
  await _settle(tester);
  expect(detail('en'), 'No voice installed');
});

testWidgets('the root follows the iPhone order: fallbacks, all languages, then the voice for each language', (tester) async {
  await _pump(tester);
  await tester.pageBack();
  await _settle(tester);
  double top(Finder finder) => tester.getTopLeft(finder).dy;
  final order = [
    top(find.byKey(const ValueKey('tts-automatic-system-fallback'))),
    top(find.byKey(const ValueKey('tts-online-fallback'))),
    top(find.byKey(const ValueKey('tts-footnote-narration'))),
    top(find.byKey(const ValueKey('models-languages-row'))),
    top(find.text('Voice for each language')),
    top(find.byKey(const ValueKey('models-language-pt'))),
  ];
  // ModelsScreenController.swift:96-107: the switches and All languages form the first group,
  // then the header and the voice of each language.
  expect(order, [...order]..sort());
  expect(find.text('Fallback voices'), findsNothing, reason: 'the iPhone first group has no header');
});

testWidgets('the root holds silence trim after footnotes and no raw model catalog (A8 parity)', (tester) async {
  await _pump(tester);
  await tester.pageBack();
  await _settle(tester);
  // ModelsScreenController.swift NarrationRow: fallbacks, footnotes, silence trim, All languages.
  final trim = find.byKey(const ValueKey('tts-silence-trim'));
  expect(trim, findsOneWidget);
  double top(Finder finder) => tester.getTopLeft(finder).dy;
  expect(top(trim), greaterThan(top(find.byKey(const ValueKey('tts-footnote-narration')))));
  expect(top(trim), lessThan(top(find.byKey(const ValueKey('models-languages-row')))));
  // The iPhone root has no card listing raw catalog ids: voices are installed on each language page.
  expect(find.text('Download all'), findsNothing);
  expect(find.byIcon(Icons.memory_outlined), findsNothing);
});

  testWidgets('a system voice for the language is its own section and can be chosen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(1000, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          embeddedConverterProvider.overrideWithValue(_ModelsConverter()),
          ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
          systemVoiceLanguagesProvider.overrideWith((_) async => const ['pt-BR']),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ModelsScreen(initialLanguage: 'pt'),
        ),
      ),
    );
    await _settle(tester);
    await _settle(tester);
    expect(find.text('System'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('model-pt-system')));
    await _settle(tester);
    expect(_stored(prefs).choiceFor('pt')?.engine, 'system');
  });

  testWidgets('the global primary and reserve menus are gone: only the two fallbacks remain', (tester) async {
    await _pump(tester);
    await tester.pageBack();
    await _settle(tester);
    expect(find.byKey(const ValueKey('narration-primary-row')), findsNothing);
    expect(find.byKey(const ValueKey('narration-secondary-row')), findsNothing);
    expect(find.byKey(const ValueKey('tts-use-recommended-defaults')), findsNothing);
    expect(find.byKey(const ValueKey('tts-automatic-system-fallback')), findsOneWidget);
    expect(find.textContaining('Allow online fallback'), findsWidgets);
  });

  testWidgets('opening Models moves a specific global primary voice to its language, once', (tester) async {
    const preferences = TtsPreferences(
      primary: TtsSelection.faber,
      secondary: TtsSelection.system,
      policyVersion: 2,
    );
    final (_, prefs) = await _pump(
      tester,
      prefsData: {'ttsPreferences': jsonEncode(preferences.toJson())},
    );
    await _settle(tester);
    expect(_stored(prefs).choiceFor('pt')?.modelId, 'pt_BR-faber-medium');
    final saved = TtsPreferences.fromJson(
      Map<String, dynamic>.from(jsonDecode(prefs.getString('ttsPreferences')!) as Map),
    );
    expect(saved.primary.representsSameRequest(TtsSelection.automaticPiper), isTrue);
    expect(saved.secondary?.engine, 'system');
  });

  testWidgets('opening Models moves a system global primary to the device languages, once', (tester) async {
    const preferences = TtsPreferences(primary: TtsSelection.system, policyVersion: 2);
    final (_, prefs) = await _pump(
      tester,
      prefsData: {'ttsPreferences': jsonEncode(preferences.toJson())},
    );
    await _settle(tester);
    final choices = _stored(prefs);
    expect(choices.byLanguage, isNotEmpty);
    expect(choices.byLanguage.values.every((s) => s.engine == 'system'), isTrue);
    final saved = TtsPreferences.fromJson(
      Map<String, dynamic>.from(jsonDecode(prefs.getString('ttsPreferences')!) as Map),
    );
    expect(saved.primary.representsSameRequest(TtsSelection.automaticPiper), isTrue);
    await tester.pageBack();
    await _settle(tester);
    final tile = tester.widget<ListTile>(find.byKey(ValueKey('models-language-${choices.byLanguage.keys.first}')));
    expect((tile.subtitle! as Text).data, 'System voice');
  });

  testWidgets(
    'an unavailable converter shows a message instead of an empty screen',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            embeddedConverterProvider.overrideWithValue(
              UnavailableEmbeddedConverter(),
            ),
            ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
            systemVoiceLanguagesProvider.overrideWith((_) async => const <String>[]),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ModelsScreen(),
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('models-languages-row')));
      await _settle(tester);
      await _settle(tester);
      expect(find.text('The model list could not be loaded'), findsOneWidget);
    },
  );

  testWidgets('Settings offers one Models row that opens the screen', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(800, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          embeddedConverterProvider.overrideWithValue(_ModelsConverter()),
          ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
          systemVoiceLanguagesProvider.overrideWith((_) async => const <String>[]),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsScreen(),
        ),
      ),
    );
    await _settle(tester);
    final row = find.byKey(const ValueKey('settings-models-row'));
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await _settle(tester);
    expect(find.byType(ModelsScreen), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('models-languages-row')));
    await _settle(tester);
    await _settle(tester);
    expect(find.text('English'), findsOneWidget);
  });

  testWidgets(
    'the languages route lists the system languages first, then the most popular, then the rest',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fake = _OrderedConverter();
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            embeddedConverterProvider.overrideWithValue(fake),
            ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
            systemVoiceLanguagesProvider.overrideWith((_) async => const <String>[]),
            // The system asks for Icelandic first, then Portuguese.
            systemLocalesProvider.overrideWithValue(const [
              Locale('is'),
              Locale('pt', 'BR'),
            ]),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ModelsScreen(),
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('models-languages-row')));
      await _settle(tester);
      await _settle(tester);
      double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
      // System languages in system order, then ranked ones by rank, then the rest alphabetically.
      final order = [
        'language-is',
        'language-pt',
        'language-en',
        'language-fr',
        'language-cy',
        'language-sq',
      ];
      for (var i = 0; i + 1 < order.length; i++) {
        expect(
          top(order[i]),
          lessThan(top(order[i + 1])),
          reason: '${order[i]} before ${order[i + 1]}',
        );
      }
      expect(top('models-group-system'), lessThan(top('language-is')));
      expect(top('language-pt'), lessThan(top('models-group-popular')));
      expect(top('models-group-popular'), lessThan(top('language-en')));
      expect(top('language-fr'), lessThan(top('models-group-others')));
      expect(top('models-group-others'), lessThan(top('language-cy')));
    },
  );
  _languagesRowIsFirstTest();
}

// The Languages row closes the first group, as on the iPhone (ModelsScreenController.swift:96), so
// on a small phone it can sit below the fold: it must still be built, reachable by scrolling and
// open the languages (A8 #1441: a tap at an unbuilt row missed it).
void _languagesRowIsFirstTest() {
  testWidgets(
    'the Languages row is reachable on a phone and opens the languages',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      tester.view.physicalSize = const Size(400, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            embeddedConverterProvider.overrideWithValue(_ModelsConverter()),
            ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
            systemVoiceLanguagesProvider.overrideWith((_) async => const <String>[]),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const ModelsScreen(),
          ),
        ),
      );
      await _settle(tester);
      final row = find.byKey(const ValueKey('models-languages-row'));
      await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
      await _settle(tester);
      expect(row, findsOneWidget);
      expect(tester.getRect(row).bottom, lessThanOrEqualTo(700));
      await tester.tap(row);
      await _settle(tester);
      await _settle(tester);
      expect(find.byType(ModelsLanguagesScreen), findsOneWidget);
    },
  );
}

class _OrderedConverter extends _ModelsConverter {
  @override
  Future<List<TtsCatalogLanguage>> ttsCatalogLanguages() async => const [
    TtsCatalogLanguage(tag: 'cy', modelCount: 1),
    TtsCatalogLanguage(tag: 'en', modelCount: 1, popularityRank: 1),
    TtsCatalogLanguage(tag: 'fr', modelCount: 1, popularityRank: 4),
    TtsCatalogLanguage(tag: 'is', modelCount: 1),
    TtsCatalogLanguage(tag: 'pt', modelCount: 3, popularityRank: 3),
    TtsCatalogLanguage(tag: 'sq', modelCount: 1),
  ];
}
