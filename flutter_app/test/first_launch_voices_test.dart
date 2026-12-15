import 'package:flutter_app/features/conversion/embedded_converter.dart';
import 'package:flutter_app/features/conversion/first_launch_voices.dart';
import 'package:flutter_app/features/conversion/model_install/model_install_models.dart';
import 'package:flutter_app/features/conversion/model_install/model_install_runner.dart'
    show ModelInstallCancellation;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Converter extends UnavailableEmbeddedConverter
    implements FirstLaunchVoicesCapable {
  _Converter({this.fail = false});

  final bool fail;
  final installed = <String>[];
  final plans = <List<String>>[];

  @override
  bool get supportsFirstLaunchVoices => true;

  @override
  Future<List<FirstLaunchVoice>> firstLaunchVoices({
    required List<String> deviceLanguages,
    required List<String> installedModelIds,
    required String platform,
    int? androidApi,
  }) async {
    plans.add(deviceLanguages);
    return [
      for (final language
          in deviceLanguages.map((t) => t.split('-').first).toSet())
        if (language == 'pt' &&
            !installedModelIds.contains('pt_BR-faber-medium'))
          const FirstLaunchVoice(
            language: 'pt',
            modelId: 'pt_BR-faber-medium',
            downloadBytes: 63228241,
            licenceId: 'CC0-1.0',
          ),
    ];
  }

  @override
  Stream<ModelInstallEvent> installTtsModelWithProgress({
    required String modelId,
    required String root,
    ModelInstallCancellation? cancellation,
  }) async* {
    installed.add(modelId);
    yield ModelInstallEvent(
      sequence: 1,
      modelId: modelId,
      stage: fail ? ModelInstallStage.failed : ModelInstallStage.completed,
      bytesCompleted: 1,
      bytesTotal: 1,
    );
  }
}

void main() {
  androidFirstLaunchTests();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'the device language voice is installed once, with progress, and reported',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final converter = _Converter();
      final events = <String>[];
      final done = await runFirstLaunchVoices(
        converter: converter,
        prefs: prefs,
        root: '/models',
        deviceLanguages: const ['pt-BR'],
        installedModelIds: const [],
        platform: 'Linux',
        onProgress: (voice, event) =>
            events.add('${voice.modelId}:${event.stage.name}'),
      );
      expect(converter.installed, ['pt_BR-faber-medium']);
      expect(done.map((v) => v.modelId), ['pt_BR-faber-medium']);
      expect(events, ['pt_BR-faber-medium:completed']);
    },
  );

  test('a voice already tried is never installed again, even after the user removed it', () async {
    final prefs = await SharedPreferences.getInstance();
    for (var run = 0; run < 2; run++) {
      final converter = _Converter();
      await runFirstLaunchVoices(
        converter: converter,
        prefs: prefs,
        root: '/models',
        deviceLanguages: const ['pt-BR'],
        installedModelIds: const [],
        platform: 'Linux',
      );
      expect(converter.installed, run == 0 ? ['pt_BR-faber-medium'] : isEmpty);
    }
  });

  test('a failed download is retried at the next launch', () async {
    final prefs = await SharedPreferences.getInstance();
    final failing = _Converter(fail: true);
    final done = await runFirstLaunchVoices(
      converter: failing,
      prefs: prefs,
      root: '/models',
      deviceLanguages: const ['pt-BR'],
      installedModelIds: const [],
      platform: 'Linux',
    );
    expect(done, isEmpty);
    final retry = _Converter();
    await runFirstLaunchVoices(
      converter: retry,
      prefs: prefs,
      root: '/models',
      deviceLanguages: const ['pt-BR'],
      installedModelIds: const [],
      platform: 'Linux',
    );
    expect(retry.installed, ['pt_BR-faber-medium']);
  });

  test('a converter without the Rust plan installs nothing', () async {
    final prefs = await SharedPreferences.getInstance();
    final done = await runFirstLaunchVoices(
      converter: const UnavailableEmbeddedConverter(),
      prefs: prefs,
      root: '/models',
      deviceLanguages: const ['pt-BR'],
      installedModelIds: const [],
      platform: 'Linux',
    );
    expect(done, isEmpty);
  });

  test('FirstLaunchVoice parses the Rust JSON', () {
    final voice = FirstLaunchVoice.fromJson({
      'language': 'pt',
      'model_id': 'pt_BR-faber-medium',
      'download_bytes': 63228241,
      'licence_id': 'CC0-1.0',
      'attribution': 'credit',
    });
    expect(voice.attribution, 'credit');
    expect(voice.licenceId, 'CC0-1.0');
  });
}

void androidFirstLaunchTests() {
  test('the Android converter plans first-launch voices with the Rust plan', () async {
    final converter = AndroidEmbeddedConverter(
      firstLaunchPlan: (request) {
        expect(request, contains('"platform":"Android"'));
        return '{"models":[{"language":"pt","model_id":"pt_BR-faber-medium","download_bytes":1,"licence_id":"CC0-1.0"}]}';
      },
    );
    expect(converter.supportsFirstLaunchVoices, isTrue);
    final plan = await converter.firstLaunchVoices(
      deviceLanguages: ['pt-BR'],
      installedModelIds: const [],
      platform: 'Android',
    );
    expect(plan.single.modelId, 'pt_BR-faber-medium');
  });
}
