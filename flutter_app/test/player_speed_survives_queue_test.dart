import 'package:flutter_app/features/playback/audio_player_service.dart';
import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> loadQueue(AudioPlayerService player) => player.setQueue([
    ChapterProgress(
      index: 0,
      name: 'Chapter0',
      status: 'done',
      downloadUrl: Uri.file('/tmp/none.mp3').toString(),
    ),
  ]);

  test('a speed set before the queue loads is still the native speed after', () async {
    final native = AudioPlayer(
      handleInterruptions: false,
      handleAudioSessionActivation: false,
    );
    final player = AudioPlayerService(player: native);
    await player.setSpeed(1.5);
    await loadQueue(player);
    expect(native.speed, 1.5);
    expect(player.speed, 1.5);
  });

  test('the speed is reapplied when a platform player reports a reset to 1.0', () async {
    final native = AudioPlayer(
      handleInterruptions: false,
      handleAudioSessionActivation: false,
    );
    final player = AudioPlayerService(player: native);
    await player.setSpeed(1.5);
    await native.setSpeed(1.0); // a new platform session starts at 1.0
    await loadQueue(player);
    expect(native.speed, 1.5, reason: 'the chosen speed outlives a source load');
  });
}
