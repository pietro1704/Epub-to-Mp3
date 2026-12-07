//! How far playback steps back when a book resumes after a pause, shared by every client
//! (card RESUME-REWIND-AFTER-PAUSE).
//!
//! Each client keeps, per book, when that book was last paused or stopped (the time its
//! saved position was written) and asks this rule how far to step back when that book
//! resumes. A pause of at least [`SHORT_PAUSE_SECONDS`] is short, one of at least
//! [`LONG_PAUSE_SECONDS`] is long; anything shorter resumes exactly where it stopped.
//! Each length has its own user setting, one of [`REWIND_OPTIONS`] seconds.
//!
//! The rewind stays inside the chapter that was playing: positions are chapter-relative
//! and the result never goes below the chapter start, so the reader keeps following the
//! same chapter. A client that already stepped back when it saved the position (for
//! example a position saved while playing) passes that as `alreadyRewoundSeconds`, and
//! only the difference is applied.
use serde::{Deserialize, Serialize};

/// Idle time, in seconds, from which a pause is short: 5 minutes.
pub const SHORT_PAUSE_SECONDS: f64 = 5.0 * 60.0;
/// Idle time, in seconds, from which a pause is long: 1 day.
pub const LONG_PAUSE_SECONDS: f64 = 24.0 * 60.0 * 60.0;
/// The rewind choices, in seconds; 0 is Off.
pub const REWIND_OPTIONS: [u32; 6] = [0, 5, 10, 15, 30, 60];
/// Default rewind after a short pause.
pub const DEFAULT_SHORT_REWIND_SECONDS: u32 = 10;
/// Default rewind after a long pause.
pub const DEFAULT_LONG_REWIND_SECONDS: u32 = 30;

/// How long the book was left alone.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum PauseLength {
    None,
    Short,
    Long,
}

/// The pause length of `idle_seconds`; an unknown or negative idle time is no pause.
pub fn pause_length(idle_seconds: f64) -> PauseLength {
    if idle_seconds >= LONG_PAUSE_SECONDS {
        PauseLength::Long
    } else if idle_seconds >= SHORT_PAUSE_SECONDS {
        PauseLength::Short
    } else {
        PauseLength::None
    }
}

/// `seconds` when it is one of [`REWIND_OPTIONS`], otherwise `default`.
pub fn valid_rewind_seconds(seconds: Option<f64>, default: u32) -> u32 {
    seconds
        .and_then(|seconds| {
            REWIND_OPTIONS
                .into_iter()
                .find(|option| f64::from(*option) == seconds)
        })
        .unwrap_or(default)
}

/// What a client sends when a book resumes. Times are milliseconds since the Unix epoch;
/// positions are seconds into the current chapter.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResumeRewindRequest {
    #[serde(default)]
    pub paused_at_ms: Option<f64>,
    pub now_ms: f64,
    pub position_seconds: f64,
    #[serde(default)]
    pub short_rewind_seconds: Option<f64>,
    #[serde(default)]
    pub long_rewind_seconds: Option<f64>,
    #[serde(default)]
    pub already_rewound_seconds: Option<f64>,
}

/// How far to step back and where that lands in the chapter.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ResumeRewind {
    pub pause: PauseLength,
    pub rewind_seconds: f64,
    pub position_seconds: f64,
}

/// The rewind for `request`.
pub fn resume_rewind(request: &ResumeRewindRequest) -> ResumeRewind {
    let position = if request.position_seconds.is_finite() {
        request.position_seconds.max(0.0)
    } else {
        0.0
    };
    let idle_seconds = request
        .paused_at_ms
        .map_or(f64::NAN, |paused_at| (request.now_ms - paused_at) / 1000.0);
    let pause = pause_length(idle_seconds);
    let setting = match pause {
        PauseLength::None => 0,
        PauseLength::Short => {
            valid_rewind_seconds(request.short_rewind_seconds, DEFAULT_SHORT_REWIND_SECONDS)
        }
        PauseLength::Long => {
            valid_rewind_seconds(request.long_rewind_seconds, DEFAULT_LONG_REWIND_SECONDS)
        }
    };
    let already = request
        .already_rewound_seconds
        .filter(|seconds| seconds.is_finite())
        .unwrap_or(0.0)
        .max(0.0);
    let rewind_seconds = (f64::from(setting) - already).max(0.0).min(position);
    ResumeRewind {
        pause,
        rewind_seconds,
        position_seconds: position - rewind_seconds,
    }
}

/// `{pausedAtMs?, nowMs, positionSeconds, shortRewindSeconds?, longRewindSeconds?,
/// alreadyRewoundSeconds?}` in, `{pause, rewindSeconds, positionSeconds}` out.
pub fn resume_rewind_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: ResumeRewindRequest = serde_json::from_str(request_json)?;
    serde_json::to_string(&resume_rewind(&request))
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Options {
    options: [u32; 6],
    short_rewind_seconds: u32,
    long_rewind_seconds: u32,
    short_pause_seconds: f64,
    long_pause_seconds: f64,
}

/// The choices, the defaults and the thresholds the settings show:
/// `{options, shortRewindSeconds, longRewindSeconds, shortPauseSeconds, longPauseSeconds}`.
pub fn resume_rewind_options_json() -> String {
    serde_json::to_string(&Options {
        options: REWIND_OPTIONS,
        short_rewind_seconds: DEFAULT_SHORT_REWIND_SECONDS,
        long_rewind_seconds: DEFAULT_LONG_REWIND_SECONDS,
        short_pause_seconds: SHORT_PAUSE_SECONDS,
        long_pause_seconds: LONG_PAUSE_SECONDS,
    })
    .expect("options serialize")
}

#[cfg(test)]
#[path = "resume_rewind_tests.rs"]
mod tests;
