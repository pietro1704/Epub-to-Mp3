import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;

import 'package:ffi/ffi.dart';

import '../../models/tts_preferences.dart';
import 'desktop_conversion_worker.dart';
import 'desktop_ffi_bindings.dart';
import 'desktop_session_reader.dart';
import 'embedded_converter.dart';

/// Owns the desktop conversion jobs: the serial worker queue, one native job control per
/// output directory, and the audio chunk polling of a running conversion.
final class DesktopConversionRunner {
  DesktopConversionRunner(
    this._library,
    this._libraryPath,
    this._workerLibraryAvailable,
    this._sessions,
  );

  final ffi.DynamicLibrary _library;
  final String _libraryPath;
  final bool _workerLibraryAvailable;
  final DesktopSessionReader _sessions;
  final Map<String, int> _controls = {};
  Future<void> _queue = Future<void>.value();

  /// Cancellation shares only a native control address, never an isolate-owned session.
  Future<void> cancel(String outputPath) async {
    final address = _controls[outputPath];
    if (address == null) return;
    _library.lookupFunction<FfiControlActionNative, FfiControlActionDart>(
      'converter_job_control_cancel',
    )(ffi.Pointer.fromAddress(address));
  }

  void requireWorkerLibrary() {
    if (!_workerLibraryAvailable) {
      throw EmbeddedConverterUnavailable(
        'Injected desktop libraries require a libraryPath for worker operations',
      );
    }
  }

  Future<T> enqueueWorker<T>(Future<T> Function() launch) {
    final result = _queue.then((_) => launch());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<String> run(
    String input,
    String output,
    int start,
    int end,
    String? options, {
    Future<void> Function(Map<String, dynamic>)? onChunk,
    int? textOffset,
  }) async {
    requireWorkerLibrary();
    if (_controls.containsKey(output)) {
      throw EmbeddedConversionFailure(
        'CONVERSION_BUSY',
        'An active conversion already owns this output directory',
      );
    }
    final freeControl = _library
        .lookupFunction<FfiControlActionNative, FfiControlActionDart>(
          'converter_job_control_free',
        );
    final control = _library
        .lookupFunction<FfiControlCreateNative, FfiControlCreateDart>(
          'converter_job_control_create',
        )();
    if (control == ffi.nullptr) {
      throw EmbeddedConversionFailure('CONTROL_UNAVAILABLE', _sessions.error());
    }
    if (textOffset != null) {
      try {
        using((arena) {
          final setPosition = _library
              .lookupFunction<FfiControlJsonNative, FfiControlJsonDart>(
                'converter_job_control_set_listening_position_json_v2',
              );
          if (!setPosition(
            control,
            jsonEncode({
              'version': 2,
              'chapter_index': start,
              'text_offset': textOffset,
            }).toNativeUtf8(allocator: arena),
          )) {
            throw StateError('Rust rejected the requested source text range');
          }
        });
      } catch (_) {
        freeControl(control);
        rethrow;
      }
    }
    _controls[output] = control.address;
    final request = DesktopConversionRequest(
      libraryPath: _libraryPath,
      inputPath: input,
      outputPath: output,
      chapterStart: start,
      chapterEnd: end,
      optionsJson: options ?? const TtsPreferences.appDefaults().optionsJson(),
      controlAddress: control.address,
    );
    Timer? polling;
    var pollingStopped = false;
    var idlePolls = 0;
    Future<bool>? currentDrain;
    Object? chunkFailure;
    // Resolved once per conversion, not on every poll.
    final take = onChunk == null
        ? null
        : _library.lookupFunction<
            FfiControlChunkTakeNative,
            FfiControlChunkTakeDart
          >('converter_job_control_take_audio_chunk_json');
    // Returns whether at least one chunk was delivered.
    Future<bool> drainChunks() async {
      if (onChunk == null || take == null || chunkFailure != null) {
        return false;
      }
      var delivered = false;
      try {
        while (true) {
          final pointer = take(control);
          if (pointer == ffi.nullptr) break;
          final event = Map<String, dynamic>.from(
            jsonDecode(_sessions.readString(pointer)) as Map,
          );
          if (event['error'] != null) {
            throw EmbeddedConversionFailure(
              'CHUNK_DELIVERY_FAILED',
              '${event['error']}',
            );
          }
          await onChunk(event);
          delivered = true;
        }
      } catch (error) {
        chunkFailure = error;
        await cancel(output);
      }
      return delivered;
    }

    void schedulePoll() {
      if (pollingStopped) return;
      // 20 ms while chunks flow; back off while the queue stays empty.
      final delay = idlePolls < 3 ? 20 : (idlePolls < 10 ? 50 : 100);
      polling = Timer(Duration(milliseconds: delay), () async {
        // One timer is outstanding at a time, so drains never overlap.
        final drain = drainChunks();
        currentDrain = drain;
        final delivered = await drain;
        currentDrain = null;
        idlePolls = delivered ? 0 : idlePolls + 1;
        schedulePoll();
      });
    }

    try {
      if (onChunk != null) {
        final enabled = _library
            .lookupFunction<
              FfiControlChunkEnableNative,
              FfiControlChunkEnableDart
            >('converter_job_control_enable_audio_chunks')(control);
        if (!enabled) {
          throw EmbeddedConversionFailure(
            'STREAM_UNAVAILABLE',
            'Rust audio chunk queue could not be enabled',
          );
        }
        schedulePoll();
      }
    } catch (_) {
      _controls.remove(output);
      freeControl(control);
      rethrow;
    }
    final result = enqueueWorker(() => runDesktopConversionWorker(request));
    try {
      final raw = await result;
      pollingStopped = true;
      polling?.cancel();
      await currentDrain;
      await drainChunks();
      if (chunkFailure != null) throw chunkFailure!;
      return raw;
    } finally {
      pollingStopped = true;
      polling?.cancel();
      await currentDrain;
      _controls.remove(output);
      freeControl(control);
    }
  }
}
