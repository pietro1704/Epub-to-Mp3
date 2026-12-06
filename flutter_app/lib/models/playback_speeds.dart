/// The playback speeds every player menu offers; the iPhone 16e app
/// (`PlaybackRate.primaryRates`) is the reference.
const kPlaybackSpeeds = <double>[0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0];

/// The menu and button label for [speed], as the 16e `PlaybackRate.shortLabel`:
/// whole rates drop the decimals ("1x", "2x"), the others keep them ("0.75x", "2.5x").
String playbackSpeedLabel(double speed) =>
    speed == speed.roundToDouble() ? '${speed.toInt()}x' : '${speed}x';
