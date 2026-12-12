import '../../services/conversion/desktop_conversion_runner.dart';
import '../../services/conversion/embedded_converter.dart';
import 'growing_chapter_audio_source.dart';

/// Desktop chapter conversions that publish playable audio chunks while Rust synthesizes.
final class DesktopChapterStreams {
  DesktopChapterStreams(this._runner);

  final DesktopConversionRunner _runner;
  final Map<String, GrowingChapterAudioSource> _streams = {};

  Future<ConvertedChapterAudio> stream({
    required String inputPath,
    required String outputPath,
    required int chapterIndex,
    String? optionsJson,
    required Future<void> Function(GrowingChapterAudioSource) onFirstAudio,
  }) async {
    if (_streams.containsKey(outputPath)) {
      throw EmbeddedConversionFailure(
        'CONVERSION_BUSY',
        'An active stream already owns this output directory',
      );
    }
    final source = GrowingChapterAudioSource(outputPath);
    _streams[outputPath] = source;
    final delivery = FirstAudioDelivery();
    try {
      final raw = await _runner.run(
        inputPath,
        outputPath,
        chapterIndex,
        chapterIndex,
        optionsJson,
        onChunk: (event) async {
          if (event['chapterIndex'] != chapterIndex) {
            throw EmbeddedConversionFailure(
              'CHAPTER_INDEX_MISMATCH',
              'Rust published a chunk for another chapter',
            );
          }
          await source.append(
            (event['chunkIndex'] as num).toInt(),
            event['path'] as String,
          );
          if (!delivery.started && source.chunkCount > 0) {
            delivery.start(() => onFirstAudio(source), (error) {
              source.fail(error);
              return _runner.cancel(outputPath);
            });
          }
        },
      );
      if (!delivery.started) {
        throw EmbeddedConversionFailure(
          'EMPTY_CHAPTER_STREAM',
          'Rust returned no playable audio chunks',
        );
      }
      final result = ConvertedChapterAudio.fromNativeResult(
        raw,
        expectedChapterIndex: chapterIndex,
      );
      source.complete(completedPath: result.path);
      await delivery.join();
      return result;
    } catch (error) {
      source.fail(error);
      delivery.throwIfFailed();
      rethrow;
    } finally {
      _streams.remove(outputPath);
    }
  }

  Future<void> cancel(String outputPath) async {
    _streams[outputPath]?.fail(StateError('Chapter stream cancelled'));
    await _runner.cancel(outputPath);
  }

  Future<ConvertedChapterAudio> positioned({required String inputPath,
    required String outputPath, required int chapterIndex, required int textOffset,
    String? optionsJson, Future<void> Function(GrowingChapterAudioSource)? onFirstAudio}) async {
    final source = onFirstAudio == null ? null : GrowingChapterAudioSource(outputPath);
    if (_streams.containsKey(outputPath)) throw StateError('This output already owns an active stream');
    if (source != null) _streams[outputPath] = source;
    final delivery = FirstAudioDelivery();
    try {
      final raw = await _runner.run(inputPath, outputPath, chapterIndex, chapterIndex, optionsJson,
        textOffset: textOffset,
        onChunk: source == null ? null : (event) async {
          if (event['chapterIndex'] != chapterIndex) throw StateError('Rust published another source chapter');
          await source.append((event['chunkIndex'] as num).toInt(), event['path'] as String);
          if (!delivery.started && source.chunkCount > 0) {
            delivery.start(() => onFirstAudio!(source), (error) {
              source.fail(error);
              return _runner.cancel(outputPath);
            });
          }
        });
      final result = ConvertedChapterAudio.fromNativeResult(raw, expectedChapterIndex: chapterIndex);
      if (result.textOffset != textOffset) throw StateError('Rust returned another source text range');
      if (source != null && !delivery.started) throw StateError('Rust returned no playable source chunks');
      source?.complete(completedPath: result.path);
      await delivery.join();
      return result;
    } catch (error) { source?.fail(error); delivery.throwIfFailed(); rethrow; }
    finally { _streams.remove(outputPath); }
  }
}
