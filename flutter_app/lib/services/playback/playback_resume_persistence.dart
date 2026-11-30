import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_player_service.dart';
import '../storage/resume_store.dart';

/// Saves the active local queue position while the app is playing or leaving
/// the foreground, so a rebuilt queue can resume after a process restart.
class PlaybackResumePersistence with WidgetsBindingObserver {
  PlaybackResumePersistence({
    required this._player,
    required SharedPreferences preferences,
    required this._bookId,
  }) : _store = ResumeStore(preferences) {
    WidgetsBinding.instance.addObserver(this);
    _positionSubscription = _player.position.listen((_) {
      // A chapter that is still growing ticks every 16 ms, and Android rewrites
      // the whole preferences file per write: one write per tick starves every
      // other save in the app. Pause and backgrounding still save at once.
      if (_sinceTickSave.isRunning && _sinceTickSave.elapsed < _tickInterval) {
        return;
      }
      if (!_player.isPlaying) return;
      _sinceTickSave
        ..reset()
        ..start();
      unawaited(save());
    });
    _playingSubscription = _player.playing.listen((playing) {
      if (!playing) unawaited(save(force: true));
    });
  }

  final AudioPlayerInterface _player;
  final String? Function() _bookId;
  final ResumeStore _store;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<bool>? _playingSubscription;
  Future<void>? _pendingSave;
  static const _tickInterval = Duration(seconds: 1);
  final _sinceTickSave = Stopwatch();

  Future<void> save({bool force = false}) {
    if (!force && !_player.isPlaying) return Future<void>.value();
    // The queue's owner, not the book on screen: opening another book changes
    // the latter while this queue is still loaded.
    final id = _player.currentBookId ?? _bookId();
    final chapter = _player.currentIndexValue;
    if (id == null || chapter == null || chapter < 0) {
      return Future<void>.value();
    }
    final seconds = _player.positionSeconds;
    final previous = _pendingSave;
    final next = () async {
      if (previous != null) await previous;
      await _store.saveBookPosition(id, chapter, seconds);
    }();
    _pendingSave = next;
    return next;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(save(force: true));
    }
  }

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    await save(force: true);
    await _positionSubscription?.cancel();
    await _playingSubscription?.cancel();
  }
}
