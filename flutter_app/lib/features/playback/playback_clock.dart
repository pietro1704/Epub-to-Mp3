import '../conversion/converter_core_json.dart';

/// Real seconds needed to hear [audioSeconds] at [speed], by
/// `converter_core::playback_clock`.
double clockSeconds(double audioSeconds, double speed) =>
    ConverterCoreJson.sharedIfAvailable?.playbackClockSeconds(audioSeconds, speed) ?? audioSeconds;
