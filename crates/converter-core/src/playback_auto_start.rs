//! Whether a reopened book starts playing by itself (card AUTO-RESUME-PLAYBACK-ON-OPEN-20261209).
//!
//! When the app opens and the last book was stopped mid-way, playback may continue from the exact
//! place restored by [`crate::playback_resume::restore_target`]. Each client keeps the setting in
//! its own preferences ("Resume playback when the app opens", on by default) and asks
//! [`decide`] on a cold launch, again until the restored seek has landed. The rule is
//! conservative: it never starts a book that was never started or is finished, never starts while
//! something else is playing (this app, another app) or after the listener paused on purpose, and
//! never before the player holds the restored chapter at the restored time.
use serde::{Deserialize, Serialize};

use crate::playback_resume::ResumePoint;

/// The setting before the user chose: on.
pub const DEFAULT_ENABLED: bool = false;
/// How close the player's clock must be to the restored time for the seek to count as landed.
pub const SEEK_TOLERANCE_SECONDS: f64 = 1.0;
/// A saved time under this on the first chapter is the start of the book, not a place in it.
pub const STARTED_MIN_SECONDS: f64 = 1.0;
/// A saved time this close to the end of the last chapter is a finished book.
pub const FINISHED_TAIL_SECONDS: f64 = 2.0;

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AutoStartRequest {
    /// The stored setting; `None` before the user chose (the default applies).
    #[serde(default)]
    pub enabled: Option<bool>,
    /// True on a cold launch or when the book is reopened; false for a foreground return.
    #[serde(default)]
    pub cold_open: bool,
    /// Where the listener stopped; `None` for a book that was never listened to.
    #[serde(default)]
    pub saved: Option<ResumePoint>,
    /// The book's own number of its first and last chapter.
    #[serde(default)]
    pub first_chapter_index: i64,
    #[serde(default)]
    pub last_chapter_index: Option<i64>,
    /// Length of the saved chapter's audio, when known.
    #[serde(default)]
    pub saved_chapter_seconds: Option<f64>,
    /// The restored time, and whether it was measured on this queue's own audio.
    #[serde(default)]
    pub target_seconds: f64,
    #[serde(default)]
    pub target_exact: bool,
    /// The chapter (the book's own number) and time the player holds now.
    #[serde(default)]
    pub loaded_chapter_index: Option<i64>,
    #[serde(default)]
    pub current_seconds: Option<f64>,
    /// This app is already playing.
    #[serde(default)]
    pub playing: bool,
    /// Another app is playing audio.
    #[serde(default)]
    pub other_audio_playing: bool,
    /// The listener paused in this session.
    #[serde(default)]
    pub paused_by_user: bool,
    /// The app is in the foreground.
    #[serde(default = "yes")]
    pub foreground: bool,
}

fn yes() -> bool {
    true
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Action {
    /// Play now.
    Start,
    /// The restored seek has not landed: ask again shortly.
    Wait,
    /// Stay paused.
    Skip,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Decision {
    pub action: Action,
    pub reason: &'static str,
}

fn skip(reason: &'static str) -> Decision {
    Decision {
        action: Action::Skip,
        reason,
    }
}

/// The decision for one look at the reopened book (red stub: the app never starts by itself).
pub fn decide(_request: &AutoStartRequest) -> Decision {
    skip("not_implemented")
}

/// `{defaultEnabled}`: the setting before the user chose, for the clients' settings screens.
pub fn options_json() -> String {
    serde_json::json!({ "defaultEnabled": DEFAULT_ENABLED }).to_string()
}

/// [`AutoStartRequest`] JSON in, `{action, reason}` JSON out.
pub fn decide_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: AutoStartRequest = serde_json::from_str(request_json)?;
    serde_json::to_string(&decide(&request))
}

#[cfg(test)]
#[path = "playback_auto_start_tests.rs"]
mod tests;
