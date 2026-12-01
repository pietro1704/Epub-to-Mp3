/// Real seconds needed to hear [audioSeconds] at [speed]. Mirrors
/// `converter_core::playback_clock`, checked by the shared contract cases.
double clockSeconds(double audioSeconds, double speed) =>
    audioSeconds / (speed.isFinite && speed > 0 ? speed : 1);
