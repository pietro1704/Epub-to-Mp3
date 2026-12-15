import 'package:flutter_app/features/playback/new_job_narration.dart';
import 'package:flutter_app/features/playback/playback_narration_resolver.dart';
import 'package:flutter_app/models/tts_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const current = TtsPreferences.appDefaults();
  Future<NewJobNarration> run({
    required Future<dynamic> Function() loadCatalog,
    PlaybackNarration narration = const UnchangedNarration(),
    bool Function()? isCurrent,
    List<int?>? warned,
  }) => resolveNewJobNarration(
    current: current,
    configured: current,
    loadCatalog: () async => await loadCatalog(),
    resolve: (base, api) async => narration,
    warnMissing: (base, api) => warned?.add(api),
    isCurrent: isCurrent ?? () => true,
  );

  test(
    'an unavailable catalog never blocks a new job on any transport',
    () async {
      final warned = <int?>[];
      final result = await run(
        loadCatalog: () async => throw StateError('no catalog'),
        warned: warned,
      );
      expect(result.snapshot, current);
      expect(result.missing, isNull);
      expect(warned, [null]);
    },
  );

  test('a conversion replaced while resolving stops quietly', () async {
    final result = await run(
      loadCatalog: () async => throw StateError('no catalog'),
      isCurrent: () => false,
    );
    expect(result.stale, isTrue);
  });

  test(
    'a language with no usable voice reports the missing narration',
    () async {
      const missing = MissingNarration('xx', []);
      final result = await run(
        loadCatalog: () async => throw StateError('no catalog'),
        narration: missing,
      );
      expect(result.missing, same(missing));
    },
  );
}
