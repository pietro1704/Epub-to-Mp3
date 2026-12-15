import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_app/l10n/app_localizations.dart';
import 'package:flutter_app/models/language_model_choices.dart';
import 'package:flutter_app/models/language_model_resolution.dart';
import 'package:flutter_app/models/narration_plan.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_app/features/conversion/missing_narration_dialog.dart';
import 'package:flutter_app/screens/models_language_screen.dart';
import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/playback/android_speech_fallback.dart';
import 'package:flutter_app/features/playback/playback_narration_resolver.dart';
import 'package:flutter_app/features/playback/system_voice_languages.dart';
import 'package:flutter_app/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Converter extends UnavailableEmbeddedConverter {
  _Converter({
    this.confirmed = 'pt-BR',
    this.answer,
    this.failAnalysis = false,
    this.analysis,
  });
  BookLanguageAnalysis? analysis;
  String? confirmed;
  bool failAnalysis;
  LanguageModelResolution? answer;
  int analyses = 0;
  final requests = <LanguageModelRequest>[];

  @override
  Future<BookLanguageAnalysis> bookLanguage(String path) async {
    analyses++;
    if (failAnalysis) throw StateError('unreadable book');
    if (analysis != null) return analysis!;
    return BookLanguageAnalysis(confirmed: confirmed, languages: [?confirmed]);
  }

  @override
  Future<LanguageModelResolution> resolveLanguageModel(
    LanguageModelRequest request,
  ) async {
    requests.add(request);
    return answer!;
  }
}

/// A converter that answers the narration plan (Rust R2): the resolver asks it instead of the
/// per-language resolution and keeps the legacy path only when the plan is unavailable.
class _PlanConverter extends _Converter implements NarrationPlanCapable {
  _PlanConverter({super.analysis, super.answer, this.plan, this.planFails = false});
  NarrationPlan? plan;
  bool planFails;
  final planRequests = <NarrationPlanRequest>[];

  @override
  bool get supportsNarrationPlan => true;

  @override
  Future<NarrationPlan> bookNarrationPlan(NarrationPlanRequest request) async {
    planRequests.add(request);
    if (planFails) throw StateError('plan failed');
    return plan!;
  }
}

NarrationPlan _plan({
  String? language = 'pt',
  LanguageModelResolution? main,
  bool mainMissing = false,
  bool question = false,
  List<NarrationMissingNotice> notices = const [],
  Map<String, TtsSelection> languageVoices = const {},
}) => NarrationPlan(
  decision: NarrationDecision(
    language: language,
    source: language == null ? NarrationDecisionSource.undetermined : NarrationDecisionSource.profile,
  ),
  main: main,
  languageVoices: languageVoices,
  mainMissing: mainMissing,
  needsLanguageQuestion: question,
  notifyMissing: notices,
);

const _faber = TtsSelection(engine: 'piper', modelId: 'pt_BR-faber-medium');
const _choices = LanguageModelChoices({'pt': _faber});
const _configured = TtsPreferences(
  primary: TtsSelection.automaticPiper,
  secondary: TtsSelection.system,
);

Future<(BookLanguageCache, String)> _fixture() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final dir = await Directory.systemTemp.createTemp('narration-resolver-');
  addTearDown(() => dir.delete(recursive: true));
  final book = File('${dir.path}/book.epub')..writeAsBytesSync([1, 2, 3]);
  return (BookLanguageCache(prefs), book.path);
}

Future<PlaybackNarration> _resolve(
  _Converter converter,
  BookLanguageCache cache,
  String path, {
  LanguageModelChoices choices = LanguageModelChoices.empty,
  TtsPreferences configured = _configured,
  Set<String> installed = const {'pt_BR-faber-medium'},
  List<String> systemVoices = const [],
  bool explicitSelection = false,
  String? correctedLanguage,
  TtsSelection? bookVoice,
}) => resolvePlaybackNarration(
  correctedLanguage: correctedLanguage,
  bookVoice: bookVoice,
  converter: converter,
  cache: cache,
  bookId: 'book',
  bookPath: path,
  configured: configured,
  choices: choices,
  installedModelIds: () async => installed,
  systemVoices: () async => systemVoices,
  platform: 'Linux',
  explicitSelection: explicitSelection,
);

LanguageModelResolution _answer(
  LanguageModelStatus status, {
  TtsSelection? selection,
  String? source,
  MissingLanguageModel? missing,
}) => LanguageModelResolution(
  bookLanguage: 'x',
  status: status,
  selection: selection,
  source: source,
  missing: missing,
);

const _lessac = TtsSelection(engine: 'piper', modelId: 'en_US-lessac-medium');
const _missing = MissingLanguageModel(
  language: 'en',
  suggested: [SuggestedModel(modelId: 'en_US-lessac-medium')],
);
const _faberPrimary = TtsPreferences(
  primary: TtsSelection.faber,
  secondary: TtsSelection.system,
  policyVersion: 2,
);

BookLanguageAnalysis _analysis({
  String? confirmed,
  List<String> languages = const [],
  String? declared,
  String? primary,
}) => BookLanguageAnalysis(
  confirmed: confirmed,
  declared: declared,
  languages: languages,
  profile: primary == null
      ? null
      : BookLanguageProfile(
          classification: BookLanguageClass.monolingual,
          primary: primary,
          languages: [BookLanguageShare(language: primary, fraction: 1)],
        ),
);

void main() {
  test('the active narration voice is logged with engine, voice and fallback', () {
    expect(
      narrationVoiceLogLine(
        language: 'pt',
        status: LanguageModelStatus.systemFallback,
        source: 'automatic',
        engine: 'system',
        voice: 'Luciana',
      ),
      '[voice] language=pt status=system_fallback source=automatic engine=system voice=Luciana',
    );
    expect(
      narrationVoiceLogLine(
        language: 'pt',
        status: LanguageModelStatus.selected,
        source: 'primary',
        engine: 'piper',
        voice: null,
      ),
      '[voice] language=pt status=selected source=primary engine=piper voice=-',
    );
  });

  group('the narration comes from the plan when the converter has it', () {
    test('the request carries the correction, the choices, the installed models and the book voice', () async {
      final (cache, path) = await _fixture();
      final converter = _PlanConverter(
        analysis: _analysis(confirmed: 'en', languages: ['en'], primary: 'en'),
        plan: _plan(
          language: 'pt',
          main: _answer(LanguageModelStatus.selected, selection: _faber, source: 'book_voice'),
        ),
      );
      final result = await _resolve(
        converter,
        cache,
        path,
        choices: _choices,
        installed: {'pt_BR-faber-medium'},
        correctedLanguage: 'pt',
        bookVoice: _faber,
      );
      final request = converter.planRequests.single;
      expect(request.userCorrection, 'pt');
      expect(request.bookVoice?.modelId, 'pt_BR-faber-medium');
      expect(request.perLanguageChoices['pt']?.modelId, 'pt_BR-faber-medium');
      expect(request.installedModelIds, ['pt_BR-faber-medium']);
      expect(request.primary, isNull, reason: 'the automatic Piper entry is not a model id');
      expect(converter.requests, isEmpty, reason: 'the per-language resolution is not asked at all');
      expect(result, isA<ResolvedNarration>());
      expect((result as ResolvedNarration).preferences.primary.modelId, 'pt_BR-faber-medium');
    });

    test('a main voice that is missing stops before any audio and suggests models', () async {
      final (cache, path) = await _fixture();
      final converter = _PlanConverter(
        analysis: _analysis(confirmed: 'en', languages: ['en'], primary: 'en'),
        plan: _plan(
          language: 'en',
          mainMissing: true,
          main: LanguageModelResolution(
            bookLanguage: 'en',
            status: LanguageModelStatus.missingModel,
            missing: _missing,
          ),
        ),
      );
      final result = await _resolve(converter, cache, path);
      expect(result, isA<MissingNarration>());
      expect((result as MissingNarration).language, 'en');
      expect(result.suggested.single.modelId, 'en_US-lessac-medium');
    });

    test('an undetermined language keeps today\'s narration (the recovery asks when the job fails)', () async {
      final (cache, path) = await _fixture();
      final converter = _PlanConverter(plan: _plan(language: null, question: true));
      expect(await _resolve(converter, cache, path), isA<UnchangedNarration>());
    });

    test('when the plan fails the per-language resolution still decides', () async {
      final (cache, path) = await _fixture();
      final converter = _PlanConverter(
        analysis: _analysis(confirmed: 'en', languages: ['en'], primary: 'en'),
        planFails: true,
        answer: _answer(LanguageModelStatus.missingModel, missing: _missing),
      );
      expect(await _resolve(converter, cache, path), isA<MissingNarration>());
      expect(converter.requests, hasLength(1));
    });
  });

  group('the resolution source "book_voice" (Rust R2) is tolerated', () {
    test('it decodes as a plain source string', () {
      final resolution = LanguageModelResolution.parse(
        '{"schema_version":1,"book_language":"pt-BR","status":"selected","source":"book_voice",'
        '"selection":{"engine":"piper","model_id":"pt_BR-cadu-medium"},"reasons":[]}',
      );
      expect(resolution.status, LanguageModelStatus.selected);
      expect(resolution.source, 'book_voice');
      expect(resolution.selection?.modelId, 'pt_BR-cadu-medium');
    });

    test("a book's own voice narrates the book instead of the configured primary", () async {
      final (cache, path) = await _fixture();
      const bookVoice = TtsSelection(engine: 'piper', modelId: 'pt_BR-cadu-medium');
      final converter = _Converter(
        answer: _answer(LanguageModelStatus.selected, selection: bookVoice, source: 'book_voice'),
      );
      final result = await _resolve(converter, cache, path);
      expect(result, isA<ResolvedNarration>());
      expect((result as ResolvedNarration).preferences.primary.modelId, 'pt_BR-cadu-medium');
    });
  });

  group('the book language is the user correction, then the profile primary, then confirmed', () {
    test('the profile primary decides, not the alphabetical first of the detected languages', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        analysis: _analysis(languages: ['fr-FR', 'pt-BR'], declared: 'fr', primary: 'pt-BR'),
        answer: _answer(LanguageModelStatus.missingModel, missing: _missing),
      );
      await _resolve(converter, cache, path);
      expect(converter.requests.single.bookLanguage, 'pt-BR');
    });

    test('Rust\'s confirmed language is used when there is no profile', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        analysis: _analysis(confirmed: 'en', languages: ['cy', 'en']),
        answer: _answer(LanguageModelStatus.missingModel, missing: _missing),
      );
      await _resolve(converter, cache, path);
      expect(converter.requests.single.bookLanguage, 'en');
    });

    test('the user correction wins over what was detected', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        analysis: _analysis(confirmed: 'en', languages: ['en'], primary: 'en'),
        answer: _answer(LanguageModelStatus.missingModel, missing: _missing),
      );
      await _resolve(converter, cache, path, correctedLanguage: 'pt-BR');
      expect(converter.requests.single.bookLanguage, 'pt-BR');
    });

    test('nothing detected and nothing corrected keeps today\'s narration', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        analysis: _analysis(languages: ['fr-FR', 'pt-BR'], declared: 'fr'),
        answer: _answer(LanguageModelStatus.missingModel, missing: _missing),
      );
      final result = await _resolve(converter, cache, path);
      expect(result, isA<UnchangedNarration>());
      expect(converter.requests, isEmpty, reason: 'neither the first detected nor the declared language is guessed');
    });
  });

  group('the plan voices for the other languages reach the job', () {
    const english = TtsSelection(engine: 'piper', modelId: 'en_US-ljspeech-medium');

    test('a pt book keeping its primary still carries the en voice', () async {
      final (cache, path) = await _fixture();
      final converter = _PlanConverter(
        analysis: _analysis(confirmed: 'pt', languages: ['pt', 'en'], primary: 'pt'),
        plan: _plan(
          language: 'pt',
          main: _answer(LanguageModelStatus.selected, selection: _faber, source: 'primary'),
          languageVoices: {'en': english},
        ),
      );
      final result = await _resolve(
        converter,
        cache,
        path,
        configured: _faberPrimary,
        installed: {'pt_BR-faber-medium', 'en_US-ljspeech-medium'},
      );
      expect(result, isA<ResolvedNarration>());
      final json = (result as ResolvedNarration).preferences.toJson();
      expect((json['language_voices'] as Map)['en']['model_id'], 'en_US-ljspeech-medium');
    });
  });

  group('identical to today when the book language fits the primary', () {
    test('a compatible concrete primary leaves the job untouched', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        answer: _answer(
          LanguageModelStatus.selected,
          selection: TtsSelection.faber,
          source: 'primary',
        ),
      );
      expect(
        await _resolve(converter, cache, path, configured: _faberPrimary),
        isA<UnchangedNarration>(),
      );
      expect(converter.requests.single.primary?.modelId, 'pt_BR-faber-medium');
    });

    test('the automatic Piper primary keeps ranking installed models by language itself', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        answer: _answer(
          LanguageModelStatus.selected,
          selection: _faber,
          source: 'automatic',
        ),
      );
      expect(await _resolve(converter, cache, path), isA<UnchangedNarration>());
      expect(
        converter.requests.single.primary,
        isNull,
        reason: 'piper-auto is not a model id',
      );
    });

    test(
      'a system primary with a system voice for the language stays',
      () async {
        final (cache, path) = await _fixture();
        final converter = _Converter(
          answer: _answer(
            LanguageModelStatus.selected,
            selection: TtsSelection.system,
            source: 'primary',
          ),
        );
        expect(
          await _resolve(
            converter,
            cache,
            path,
            configured: const TtsPreferences(
              primary: TtsSelection.system,
              policyVersion: 2,
            ),
            systemVoices: ['pt-br'],
          ),
          isA<UnchangedNarration>(),
        );
      },
    );

    test(
      'an explicit selection for the job bypasses the resolver entirely',
      () async {
        final (cache, path) = await _fixture();
        final converter = _Converter(
          answer: _answer(LanguageModelStatus.missingModel, missing: _missing),
        );
        final result = await _resolve(
          converter,
          cache,
          path,
          explicitSelection: true,
        );
        expect(result, isA<UnchangedNarration>());
        expect(converter.analyses, 0);
        expect(converter.requests, isEmpty);
      },
    );

    test('an unconfirmed language, a failing analysis or an unknown status never block listening', () async {
      final (cache, path) = await _fixture();
      expect(
        await _resolve(_Converter(confirmed: null), cache, path),
        isA<UnchangedNarration>(),
      );
      expect(
        await _resolve(_Converter(failAnalysis: true), cache, path),
        isA<UnchangedNarration>(),
      );
      final converter = _Converter(
        answer: _answer(LanguageModelStatus.unknown),
      );
      expect(await _resolve(converter, cache, path), isA<UnchangedNarration>());
      expect(
        await _resolve(
          _Converter(answer: _answer(LanguageModelStatus.selected)),
          cache,
          path,
        ),
        isA<UnchangedNarration>(),
        reason: 'selected without a selection',
      );
    });
  });

  group('a book in another language than the primary, without a choice', () {
    test('uses the best installed local model', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        confirmed: 'en',
        answer: _answer(
          LanguageModelStatus.selected,
          selection: _lessac,
          source: 'automatic',
        ),
      );
      final result = await _resolve(
        converter,
        cache,
        path,
        configured: _faberPrimary,
        installed: {'pt_BR-faber-medium', 'en_US-lessac-medium'},
      ) as ResolvedNarration;
      expect(result.preferences.primary.modelId, 'en_US-lessac-medium');
      expect(
        result.preferences.secondary?.engine,
        'system',
        reason: 'the rest of the preferences is kept',
      );
      expect(converter.requests.single.perLanguageChoices, isEmpty);
    });

    test('then the system voice when the policy allows it and the platform has one', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        confirmed: 'en',
        answer: _answer(
          LanguageModelStatus.systemFallback,
          selection: TtsSelection.system,
          source: 'system',
        ),
      );
      final result = await _resolve(
        converter,
        cache,
        path,
        configured: _faberPrimary,
        systemVoices: ['en-us'],
      ) as ResolvedNarration;
      expect(result.preferences.primary.engine, 'system');
      final request = converter.requests.single;
      expect(request.allowAutomaticSystemVoiceFallback, isTrue);
      expect(request.systemVoices, ['en-us']);
    });

    test(
      'the system voice is not offered when the policy turns the fallback off',
      () async {
        final (cache, path) = await _fixture();
        final converter = _Converter(
          confirmed: 'en',
          answer: _answer(LanguageModelStatus.missingModel, missing: _missing),
        );
        await _resolve(
          converter,
          cache,
          path,
          configured: const TtsPreferences(
            primary: TtsSelection.faber,
            policyVersion: 1,
          ),
          systemVoices: ['en-us'],
        );
        expect(
          converter.requests.single.allowAutomaticSystemVoiceFallback,
          isFalse,
        );
      },
    );

    test(
      'then the missing-model alert, naming the language and the suggestions',
      () async {
        final (cache, path) = await _fixture();
        final converter = _Converter(
          confirmed: 'en',
          answer: _answer(LanguageModelStatus.missingModel, missing: _missing),
        );
        final result = await _resolve(
          converter,
          cache,
          path,
          configured: _faberPrimary,
        ) as MissingNarration;
        expect(result.language, 'en');
        expect(result.suggested.single.modelId, 'en_US-lessac-medium');
      },
    );

    test('a per-language choice wins and is sent to Rust', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        answer: _answer(
          LanguageModelStatus.selected,
          selection: _faber,
          source: 'per_language',
        ),
      );
      final result = await _resolve(
        converter,
        cache,
        path,
        configured: const TtsPreferences(
          primary: TtsSelection.edge,
          allowOnlineFallback: true,
          policyVersion: 2,
        ),
        choices: _choices,
      ) as ResolvedNarration;
      expect(result.preferences.primary.modelId, 'pt_BR-faber-medium');
      expect(
        converter.requests.single.perLanguageChoices['pt']?.modelId,
        'pt_BR-faber-medium',
      );
      expect(converter.requests.single.allowOnlineFallback, isTrue);
    });

    test('the request carries the installed models and the platform', () async {
      final (cache, path) = await _fixture();
      final converter = _Converter(
        answer: _answer(
          LanguageModelStatus.selected,
          selection: _faber,
          source: 'primary',
        ),
      );
      await _resolve(
        converter,
        cache,
        path,
        installed: {'pt_BR-faber-medium', 'en_US-lessac-medium'},
      );
      final request = converter.requests.single;
      expect(request.bookLanguage, 'pt-BR');
      expect(request.platform, 'Linux');
      expect(request.installedModelIds, [
        'en_US-lessac-medium',
        'pt_BR-faber-medium',
      ]);
    });
  });

  group('system voice languages', () {
    test('eSpeak NG voices: the language column, ignoring extra languages', () async {
      const output =
          'Pty Language       Age/Gender VoiceName          File                 Other Languages\n'
          ' 5  af              --/M      Afrikaans          gmw/af               \n'
          ' 5  pt-br           --/M      Portuguese_(Brazil) roa/pt-BR            (pt 5)\n'
          ' 5  en-us           --/M      English_(America)  gmw/en-US            (en 3)\n';
      expect(parseEspeakVoiceLanguages(output), ['af', 'pt-br', 'en-us']);
    });

    test('SAPI cultures and Android locales are normalised', () async {
      expect(parseSapiLanguages('pt-BR\r\nen-US\r\n\r\n'), ['pt-br', 'en-us']);
      final android = await enumerateSystemVoiceLanguages(
        isAndroid: true,
        isLinux: false,
        isWindows: false,
        androidVoices: () async => const [
          SpeechVoice(name: 'a', locale: 'pt_BR'),
          SpeechVoice(name: 'b', locale: 'pt_BR'),
        ],
      );
      expect(android, ['pt-br']);
    });

    test(
      'a missing engine or a failing command means no system voice',
      () async {
        Future<ProcessResult> failing(String exe, List<String> args) async =>
            throw const ProcessException('espeak-ng', []);
        expect(
          await enumerateSystemVoiceLanguages(
            isAndroid: false,
            isLinux: true,
            isWindows: false,
            run: failing,
          ),
          isEmpty,
        );
        Future<ProcessResult> broken(String exe, List<String> args) async =>
            ProcessResult(0, 1, '', 'boom');
        expect(
          await enumerateSystemVoiceLanguages(
            isAndroid: false,
            isLinux: true,
            isWindows: false,
            run: broken,
          ),
          isEmpty,
        );
      },
    );

    test('Linux asks eSpeak NG for its voices', () async {
      String? asked;
      final languages = await enumerateSystemVoiceLanguages(
        isAndroid: false,
        isLinux: true,
        isWindows: false,
        run: (exe, args) async {
          asked = '$exe ${args.join(' ')}';
          return ProcessResult(0, 0, 'Pty Language\n 5  pt-br --/M x y\n', '');
        },
      );
      expect(asked, 'espeak-ng --voices');
      expect(languages, ['pt-br']);
    });
  });

  group('book language cache', () {
    test(
      'analyses a book once, across instances, until the file changes',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final dir = await Directory.systemTemp.createTemp('narration-cache-');
        addTearDown(() => dir.delete(recursive: true));
        final book = File('${dir.path}/book.epub')..writeAsBytesSync([1, 2, 3]);
        final converter = _Converter();

        var cache = BookLanguageCache(prefs);
        expect(
          (await cache.analysis(
            converter: converter,
            bookId: 'b',
            path: book.path,
          )).confirmed,
          'pt-BR',
        );
        await cache.analysis(
          converter: converter,
          bookId: 'b',
          path: book.path,
        );
        expect(converter.analyses, 1);

        cache = BookLanguageCache(prefs); // relaunch
        await cache.analysis(
          converter: converter,
          bookId: 'b',
          path: book.path,
        );
        expect(converter.analyses, 1, reason: 'restored from preferences');

        book.writeAsBytesSync([1, 2, 3, 4, 5]);
        converter.confirmed = 'en';
        expect(
          (await cache.analysis(
            converter: converter,
            bookId: 'b',
            path: book.path,
          )).confirmed,
          'en',
        );
        expect(
          converter.analyses,
          2,
          reason: 'a changed file is analysed again',
        );
      },
    );
  });

  testWidgets(
    'the missing-model alert opens the Models screen at that language and downloads nothing',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final converter = _ModelsFixtureConverter();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            embeddedConverterProvider.overrideWithValue(converter),
            ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
            systemVoiceLanguagesProvider.overrideWith((_) async => const <String>[]),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showMissingNarrationDialog(context, language: 'pt'),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        find.byKey(const ValueKey('missing-narration-dialog')),
        findsOneWidget,
      );
      expect(find.text('No narration model for Português'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('missing-narration-open-models')),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // The Models screen opens the languages route on that language (the alert lands there).
      expect(find.byType(ModelsLanguageScreen), findsOneWidget);
      // The language section starts expanded: its Automatic row is on screen.
      expect(find.byKey(const ValueKey('model-pt-automatic')), findsOneWidget);
      expect(find.byKey(const ValueKey('model-en-automatic')), findsNothing);
      expect(converter.installs, 0, reason: 'opening Models never downloads');
    },
  );

  testWidgets(
    'the missing-model alert preselects the ideal voice Rust named for that language',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final converter = _ModelsFixtureConverter();
      late BuildContext inner;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            embeddedConverterProvider.overrideWithValue(converter),
            ttsModelRootProvider.overrideWith((_) => '/fixture-models'),
            systemVoiceLanguagesProvider.overrideWith(
              (_) async => const <String>[],
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) {
                inner = context;
                return TextButton(
                  onPressed: () => showMissingNarrationDialog(
                    context,
                    language: 'pt',
                    idealModelId: 'pt_BR-faber-medium',
                  ),
                  child: const Text('go'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(
        find.byKey(const ValueKey('missing-narration-open-models')),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final choice = ProviderScope.containerOf(inner)
          .read(languageModelChoicesProvider)
          .choiceFor('pt');
      expect(choice?.engine, 'piper');
      expect(choice?.modelId, 'pt_BR-faber-medium');
      expect(converter.installs, 0, reason: 'preselecting never downloads');
    },
  );

  test('a missing-model resolution carries the ideal voice', () {
    final missing = MissingLanguageModel.fromJson({
      'language': 'pt',
      'suggested': [
        {'model_id': 'pt_BR-faber-medium', 'download_bytes': 63228241},
      ],
      'ideal': {'model_id': 'pt_BR-faber-medium', 'download_bytes': 63228241},
    });
    expect(missing.ideal?.modelId, 'pt_BR-faber-medium');
    expect(MissingLanguageModel.fromJson({'language': 'pt'}).ideal, isNull);
  });
}

class _ModelsFixtureConverter extends UnavailableEmbeddedConverter {
  int installs = 0;

  @override
  Future<List<TtsCatalogLanguage>> ttsCatalogLanguages() async => const [
    TtsCatalogLanguage(tag: 'en', modelCount: 1),
    TtsCatalogLanguage(tag: 'pt', modelCount: 1),
  ];

  @override
  Future<String> ttsModels() async =>
      '{"schema_version":3,"providers":[],"entries":[]}';

  @override
  Future<String?> ttsModelMetadata({
    required String modelId,
    required String root,
  }) async => null;

  @override
  Future<String> installTtsModelFromCatalog({
    required String modelId,
    required String root,
  }) async {
    installs++;
    return '';
  }
}
