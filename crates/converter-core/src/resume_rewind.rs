//! How far playback steps back when a book resumes after a pause, shared by every client
//! (cards RESUME-REWIND-AFTER-PAUSE and RESUME-REWIND-PER-BOOK).
//!
//! Each client keeps, per book, when that book was last paused or stopped (the time its
//! saved position was written) and asks this rule how far to step back when that book
//! resumes. A pause under [`SHORT_PAUSE_SECONDS`] is a micro pause, one of at least
//! [`SHORT_PAUSE_SECONDS`] is short and one of at least [`LONG_PAUSE_SECONDS`] is long.
//! Short and long pauses take one of [`REWIND_OPTIONS`] seconds, a micro pause one of
//! [`MICRO_REWIND_OPTIONS`].
//!
//! Each value comes from the book's own choice when it has a valid one, else from the
//! app-wide setting, else from this module's default. A book without its own choice
//! ("use default") therefore follows the app-wide setting.
//!
//! The rewind stays inside the chapter that was playing: positions are chapter-relative
//! and the result never goes below the chapter start, so the reader keeps following the
//! same chapter. A client that already stepped back when it saved the position (for
//! example a position saved while playing) passes that as `alreadyRewoundSeconds`, and
//! only the difference is applied. A client whose listener picked a new place while the
//! book was paused passes `movedAfterPause`: the book then plays from that place, whatever the pause length.
use serde::{Deserialize, Serialize};

/// Idle time, in seconds, from which a pause is short: 5 minutes.
pub const SHORT_PAUSE_SECONDS: f64 = 5.0 * 60.0;
/// Idle time, in seconds, from which a pause is long: 1 day.
pub const LONG_PAUSE_SECONDS: f64 = 24.0 * 60.0 * 60.0;
/// How far, in seconds, the player may sit from the saved place before the listener counts as
/// having moved while paused.
pub const MOVED_TOLERANCE_SECONDS: f64 = 1.0;
/// The short and long rewind choices, in seconds; 0 is Off.
pub const REWIND_OPTIONS: [u32; 6] = [0, 5, 10, 15, 30, 60];
/// The micro rewind choices, in seconds; 0 is Off.
pub const MICRO_REWIND_OPTIONS: [u32; 5] = [0, 1, 2, 3, 5];
/// Default rewind after a micro pause (under 5 minutes), as in the Voice audiobook player.
pub const DEFAULT_MICRO_REWIND_SECONDS: u32 = 2;
/// Default rewind after a short pause.
pub const DEFAULT_SHORT_REWIND_SECONDS: u32 = 10;
/// Default rewind after a long pause.
pub const DEFAULT_LONG_REWIND_SECONDS: u32 = 30;

/// How long the book was left alone.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum PauseLength {
    None,
    Micro,
    Short,
    Long,
}

/// The pause length of `idle_seconds`; an unknown or negative idle time is no pause.
pub fn pause_length(idle_seconds: f64) -> PauseLength {
    if idle_seconds >= LONG_PAUSE_SECONDS {
        PauseLength::Long
    } else if idle_seconds >= SHORT_PAUSE_SECONDS {
        PauseLength::Short
    } else if idle_seconds >= 0.0 {
        PauseLength::Micro
    } else {
        PauseLength::None
    }
}

/// `seconds` when it is one of [`REWIND_OPTIONS`], otherwise `default`.
pub fn valid_rewind_seconds(seconds: Option<f64>, default: u32) -> u32 {
    valid_choice(seconds, &REWIND_OPTIONS).unwrap_or(default)
}

fn valid_choice(seconds: Option<f64>, options: &[u32]) -> Option<u32> {
    seconds.and_then(|seconds| {
        options
            .iter()
            .copied()
            .find(|option| f64::from(*option) == seconds)
    })
}

/// The book's choice, else the app-wide one, else `default`; invalid values are skipped.
fn chosen(book: Option<f64>, global: Option<f64>, options: &[u32], default: u32) -> u32 {
    valid_choice(book, options)
        .or_else(|| valid_choice(global, options))
        .unwrap_or(default)
}

/// What a client sends when a book resumes. Times are milliseconds since the Unix epoch;
/// positions are seconds into the current chapter. `*RewindSeconds` are the app-wide
/// settings and `book*RewindSeconds` the resuming book's own; either may be absent.
#[derive(Debug, Clone, Default, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResumeRewindRequest {
    #[serde(default)]
    pub paused_at_ms: Option<f64>,
    pub now_ms: f64,
    pub position_seconds: f64,
    #[serde(default)]
    pub micro_rewind_seconds: Option<f64>,
    #[serde(default)]
    pub short_rewind_seconds: Option<f64>,
    #[serde(default)]
    pub long_rewind_seconds: Option<f64>,
    #[serde(default)]
    pub book_micro_rewind_seconds: Option<f64>,
    #[serde(default)]
    pub book_short_rewind_seconds: Option<f64>,
    #[serde(default)]
    pub book_long_rewind_seconds: Option<f64>,
    #[serde(default)]
    pub already_rewound_seconds: Option<f64>,
    #[serde(default)]
    pub moved_after_pause: Option<bool>,
    /// The place saved when the book was paused; a current position further than
    /// [`MOVED_TOLERANCE_SECONDS`] from it means the listener moved while paused.
    #[serde(default)]
    pub saved_position_seconds: Option<f64>,
}

impl ResumeRewindRequest {
    fn moved(&self) -> bool {
        self.moved_after_pause == Some(true)
            || self
                .saved_position_seconds
                .filter(|saved| saved.is_finite())
                .is_some_and(|saved| {
                    (saved - self.position_seconds).abs() > MOVED_TOLERANCE_SECONDS
                })
    }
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
        // A place the listener picked during the pause plays exactly from there, however long it was.
        _ if request.moved() => 0,
        PauseLength::None => 0,
        PauseLength::Micro => chosen(
            request.book_micro_rewind_seconds,
            request.micro_rewind_seconds,
            &MICRO_REWIND_OPTIONS,
            DEFAULT_MICRO_REWIND_SECONDS,
        ),
        PauseLength::Short => chosen(
            request.book_short_rewind_seconds,
            request.short_rewind_seconds,
            &REWIND_OPTIONS,
            DEFAULT_SHORT_REWIND_SECONDS,
        ),
        PauseLength::Long => chosen(
            request.book_long_rewind_seconds,
            request.long_rewind_seconds,
            &REWIND_OPTIONS,
            DEFAULT_LONG_REWIND_SECONDS,
        ),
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

/// `{pausedAtMs?, nowMs, positionSeconds, microRewindSeconds?, shortRewindSeconds?,
/// longRewindSeconds?, bookMicroRewindSeconds?, bookShortRewindSeconds?,
/// bookLongRewindSeconds?, alreadyRewoundSeconds?, movedAfterPause?, savedPositionSeconds?}` in,
/// `{pause, rewindSeconds, positionSeconds}` out.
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
    micro_options: [u32; 5],
    micro_rewind_seconds: u32,
}

/// The choices, the defaults and the thresholds the settings show:
/// `{options, shortRewindSeconds, longRewindSeconds, shortPauseSeconds, longPauseSeconds,
/// microOptions, microRewindSeconds}`.
pub fn resume_rewind_options_json() -> String {
    serde_json::to_string(&Options {
        options: REWIND_OPTIONS,
        short_rewind_seconds: DEFAULT_SHORT_REWIND_SECONDS,
        long_rewind_seconds: DEFAULT_LONG_REWIND_SECONDS,
        short_pause_seconds: SHORT_PAUSE_SECONDS,
        long_pause_seconds: LONG_PAUSE_SECONDS,
        micro_options: MICRO_REWIND_OPTIONS,
        micro_rewind_seconds: DEFAULT_MICRO_REWIND_SECONDS,
    })
    .expect("options serialize")
}

#[cfg(test)]
#[path = "resume_rewind_tests.rs"]
mod tests;

#[cfg(test)]
#[path = "resume_rewind_book_tests.rs"]
mod book_tests;
