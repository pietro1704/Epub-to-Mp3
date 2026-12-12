import 'package:flutter_app/models/job_snapshot.dart';
import 'package:flutter_app/features/playback/audio_player_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

class EndedPlayer extends AudioPlayer {
  EndedPlayer()
    : super(handleInterruptions: false, handleAudioSessionActivation: false);
  final sources = <AudioSource>[];
  final seeks = <(Duration, int?)>[];
  var plays = 0;
  var ended = false;

  @override
  List<AudioSource> get audioSources => sources;
  @override
  ProcessingState get processingState =>
      ended ? ProcessingState.completed : ProcessingState.ready;
  @override
  bool get playing => true;
  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> s, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    sources
      ..clear()
      ..addAll(s);
    return null;
  }

  @override
  Future<void> addAudioSource(AudioSource source) async => sources.add(source);
  @override
  Future<void> seek(Duration? position, {int? index}) async =>
      seeks.add((position ?? Duration.zero, index));
  @override
  Future<void> play() async => plays++;
}

ChapterProgress chapter(int i) =>
    ChapterProgress(index: i, downloadUrl: '/tmp/c$i.mp3');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a chapter that arrives after playback ended is played, not left silent',
      () async {
    final native = EndedPlayer();
    final service = AudioPlayerService(player: native);
    addTearDown(service.dispose);
    await service.setQueue([chapter(0)]);
    native.ended = true;
    await service.setQueue([chapter(0), chapter(1)]);
    expect(native.seeks, [(Duration.zero, 1)]);
    expect(native.plays, 1);
  });
}
