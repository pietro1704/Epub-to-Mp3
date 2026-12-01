//! What a player's clock shows: real seconds at the chosen speed. Sliders and
//! seeking stay in audio seconds.

/// Real seconds needed to hear `audio_seconds` at `speed`; an unusable speed
/// counts as normal speed.
pub fn clock_seconds(audio_seconds: f64, speed: f64) -> f64 {
    let speed = if speed.is_finite() && speed > 0.0 {
        speed
    } else {
        1.0
    };
    audio_seconds / speed
}
