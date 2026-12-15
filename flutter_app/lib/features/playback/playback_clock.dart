import '../conversion/converter_core_json.dart';

/// Real seconds needed to hear [audioSeconds] at [speed], by
/// `converter_core::playback_clock`. Without the library (tests, stubs) the same division runs
/// here, checked against the shared contract cases.
double clockSeconds(double audioSeconds, double speed) =>
    ConverterCoreJson.sharedIfAvailable?.playbackClockSeconds(
      audioSeconds,
      speed,
    ) ??
    audioSeconds / (speed.isFinite && speed > 0 ? speed : 1);
