part of 'growing_chapter_audio_source.dart';

/// The queue item of a chapter that is being synthesized.
///
/// It is not handed to just_audio as a stream source: that proxy clears
/// the response headers, which turns chunked encoding off in `dart:io`. A
/// response of unknown length then has no end, so the platform player waits
/// until its read timeout and asks for the chapter again from the first byte.
// ignore: experimental_member_use
class LiveChapterAudioSource extends ProgressiveAudioSource {
  LiveChapterAudioSource._(super.uri, this.live);

  final GrowingChapterAudioSource live;
}

/// Loopback server of the live chapters. The random path keeps other apps on
/// the device from guessing an address.
class _LiveChapterServer {
  static Future<HttpServer>? _server;
  static final Map<String, GrowingChapterAudioSource> _chapters = {};

  static Future<Uri> publish(GrowingChapterAudioSource live) async {
    final server = await (_server ??= _bind());
    final random = Random.secure();
    // Android's just_audio transport identifies live chapters by this prefix.
    final path =
        '/epubtomp3-live/${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}.mp3';
    _chapters[path] = live;
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      path: path,
    );
  }

  static Future<HttpServer> _bind() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(_serve(request)));
    return server;
  }

  static Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final live = _chapters[request.uri.path];
      if (live == null || request.method != 'GET') {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final range = RegExp(r'^bytes=(\d+)-(\d*)$')
          .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
      final start = range == null ? null : int.parse(range[1]!);
      final last = range == null ? null : int.tryParse(range[2]!);
      // ignore: experimental_member_use
      final StreamAudioResponse audio;
      try {
        audio = await live.request(start, last == null ? null : last + 1);
      } catch (error) {
        debugPrint('Live chapter request failed: $error');
        response.statusCode = live.hasFailed
            ? HttpStatus.gone
            : HttpStatus.internalServerError;
        await response.close();
        return;
      }
      response.headers.set(HttpHeaders.contentTypeHeader, audio.contentType);
      if (audio.rangeRequestsSupported) {
        response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      }
      final length = audio.contentLength;
      if (length != null) response.contentLength = length;
      final offset = audio.offset;
      if (range != null && offset != null && length != null) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $offset-${offset + length - 1}/${audio.sourceLength}',
        );
      }
      // Audio must reach the player as soon as it is synthesized.
      response.bufferOutput = false;
      await response.addStream(audio.stream);
      await response.close();
    } catch (error) {
      // The player hung up, or synthesis failed mid-response.
      debugPrint('Live chapter response ended early: $error');
    }
  }
}
