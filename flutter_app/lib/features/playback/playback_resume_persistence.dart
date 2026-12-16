import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_player_service.dart';
import '../library/storage/resume_store.dart';

/// Saves the active local queue position while the app is playing or leaving
/// the foreground, so a rebuilt queue can resume after a process restart.
class PlaybackResumePersistence with WidgetsBindingObserver {
  PlaybackResumePersistence({
    required this._player,
    required SharedPreferences preferences,
    required this._bookId,
    DateTime Function()? now,
  }) : _store = ResumeStore(preferences),
       _now = now ?? DateTime.now {
    WidgetsBinding.instance.addObserver(this);
    _positionSubscription = _player.position.listen((position) {
      if (position >= _queueStart) _placeSeen = true;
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
      unawaited(save(heard: true));
    });
    _playingSubscription = _player.playing.listen((playing) {
      // Only a pause of audio that was playing starts a pause; a first
      // not-playing event (a restored, never played queue) does not.
      final heard = _heardPlaying;
      _heardPlaying = playing;
      if (playing) _placeSeen = true;
      if (!playing) unawaited(save(force: true, heard: heard));
    });
  }

  final AudioPlayerInterface _player;
  final String? Function() _bookId;
  final ResumeStore _store;
  final DateTime Function() _now;
  bool _heardPlaying = false;
  // Set once the queue left its own start (a restore seek, a seek, playback).
  // Until then a queue mounted at 0 s shows the queue's start, not the
  // listener's place (RESUME-EXACT-POSITION-ON-REOPEN, as on Apple).
  bool _placeSeen = false;
  static const _queueStart = Duration(seconds: 1);
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<bool>? _playingSubscription;
  Future<void>? _pendingSave;
  static const _tickInterval = Duration(seconds: 1);
  final _sinceTickSave = Stopwatch();

  /// [heard] also records now as the book's last listening time, which the
  /// resume rewind measures the pause from (RESUME-REWIND-AFTER-PAUSE).
  Future<void> save({bool force = false, bool heard = false}) {
    if (!force && !_player.isPlaying) return Future<void>.value();
    // The queue's owner, not the book on screen: opening another book changes
    // the latter while this queue is still loaded.
    final id = _player.currentBookId ?? _bookId();
    final playerIndex = _player.currentIndexValue;
    if (id == null || playerIndex == null || playerIndex < 0) {
      return Future<void>.value();
    }
    // A queue can start mid-book or skip chapters: save the chapter's own number.
    final queueIndex = _player.chapterIndexForPlayerIndex(playerIndex);
    final queue = _player.chapters;
    final queued = queueIndex >= 0 && queueIndex < queue.length
        ? queue[queueIndex]
        : null;
    final chapter = queued?.index ?? queueIndex;
    final textOffset = queued?.textOffset ?? 0;
    final seconds = _player.positionSeconds;
    if (force && _isUnrestoredQueueStart(id, chapter, seconds, heard)) {
      return Future<void>.value();
    }
    final heardAt = heard || _player.isPlaying ? _now() : null;
    final previous = _pendingSave;
    final next = () async {
      if (previous != null) await previous;
      await _store.saveBookPosition(
        id,
        chapter,
        seconds,
        heardAt: heardAt,
        textOffset: textOffset,
      );
    }();
    _pendingSave = next;
    return next;
  }

  /// A forced save of a queue that was mounted but not yet restored or played
  /// (paused at its own first second) must not replace the book's saved place
  /// with that start.
  bool _isUnrestoredQueueStart(
    String id,
    int chapter,
    double seconds,
    bool heard,
  ) {
    if (_placeSeen || heard || _player.isPlaying || seconds >= 1) return false;
    final saved = _store.loadBookPosition(id);
    if (saved == null) return false;
    return saved.chapter != chapter || saved.seconds >= 1;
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
