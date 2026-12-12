import '../../models/tts_preferences.dart';

class ConversionRequest {
  const ConversionRequest({
    required this.filePath,
    required this.engine,
    required this.voice,
    required this.language,
    this.ttsPreferences = const TtsPreferences.appDefaults(),
    this.chapterStart,
    this.chapterEnd,
    this.includeCover = true,
    this.normalizeAudio = true,
    this.clearCache = false,
    this.forceReprocess = false,
  });

  final TtsPreferences ttsPreferences;
  final String filePath;
  final String engine;
  final String voice;
  final String? language;
  final int? chapterStart;
  final int? chapterEnd;
  final bool includeCover;
  final bool normalizeAudio;
  final bool clearCache;
  final bool forceReprocess;
}

typedef ConversionStarter = Future<String> Function(ConversionRequest request);
