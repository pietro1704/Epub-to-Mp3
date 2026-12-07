//! Stall detection for a running conversion.
//!
//! A stall is reported, never acted on: only the user's explicit cancel stops a
//! conversion (a background conversion is never cancelled without consent).
//! Clients render this state and keep waiting; the job returns to `progressing`
//! as soon as Rust records progress again.

use serde::Serialize;
use std::path::Path;
use std::time::{Duration, SystemTime};

/// A running conversion with no progress for this long is reported as stalled.
pub const STALL_AFTER: Duration = Duration::from_secs(10 * 60);

/// The progress log the embedded adapters append one line to per progress event.
pub const PROGRESS_LOG_FILE_NAME: &str = "conversion.log";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ConversionLivenessState {
    Progressing,
    /// No progress for [`STALL_AFTER`]; the job keeps running and recovers by itself.
    Stalled,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct ConversionLiveness {
    pub state: ConversionLivenessState,
    /// Seconds since the last recorded progress (or since the job started).
    pub idle_seconds: u64,
    pub stall_after_seconds: u64,
    /// Why the job needs attention; `None` while it progresses.
    pub reason: Option<ConversionStallReason>,
    /// What the user may do about it; empty while it progresses. Only the user's
    /// explicit choice acts: the job is never paused or cancelled automatically.
    pub actions: &'static [ConversionStallAction],
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ConversionStallReason {
    /// The progress log has not been written for the stall threshold.
    NoProgress,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ConversionStallAction {
    /// Leave the job running; it recovers by itself if progress resumes.
    KeepWaiting,
    /// Cancel the job (explicit user choice; stored books and models are kept).
    Cancel,
}

impl ConversionLiveness {
    pub fn assess(idle: Duration, stall_after: Duration) -> Self {
        let state = if idle >= stall_after {
            ConversionLivenessState::Stalled
        } else {
            ConversionLivenessState::Progressing
        };
        let stalled = state == ConversionLivenessState::Stalled;
        Self {
            state,
            idle_seconds: idle.as_secs(),
            stall_after_seconds: stall_after.as_secs(),
            reason: stalled.then_some(ConversionStallReason::NoProgress),
            actions: if stalled {
                &[
                    ConversionStallAction::KeepWaiting,
                    ConversionStallAction::Cancel,
                ]
            } else {
                &[]
            },
        }
    }

    pub fn to_json(&self) -> String {
        serde_json::to_string(self).unwrap_or_else(|_| "{}".to_owned())
    }
}

/// The newest progress write under a conversion output: its own progress log or
/// one in a job directory directly below it (the Android output root layout).
pub fn last_progress_at(output: &Path) -> Option<SystemTime> {
    let nested = std::fs::read_dir(output)
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.is_dir())
        .map(|directory| directory.join(PROGRESS_LOG_FILE_NAME));
    std::iter::once(output.join(PROGRESS_LOG_FILE_NAME))
        .chain(nested)
        .filter_map(|log| std::fs::metadata(log).and_then(|meta| meta.modified()).ok())
        .max()
}

/// Liveness of the conversion writing to `output` that started at `started_at`.
/// Progress logged before this job started (a previous or replaced job in the
/// same output) does not count as this job's progress.
pub fn conversion_liveness(
    output: &Path,
    started_at: SystemTime,
    now: SystemTime,
) -> ConversionLiveness {
    let last_progress = last_progress_at(output).map_or(started_at, |at| at.max(started_at));
    let idle = now.duration_since(last_progress).unwrap_or_default();
    ConversionLiveness::assess(idle, STALL_AFTER)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write_log(path: &Path, modified: SystemTime) {
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        let file = std::fs::File::create(path).unwrap();
        file.set_modified(modified).unwrap();
    }

    #[test]
    fn idle_shorter_than_the_threshold_is_progressing_and_at_the_threshold_is_stalled() {
        let progressing = ConversionLiveness::assess(Duration::from_secs(599), STALL_AFTER);
        assert_eq!(progressing.state, ConversionLivenessState::Progressing);
        assert_eq!(progressing.idle_seconds, 599);
        let stalled = ConversionLiveness::assess(STALL_AFTER, STALL_AFTER);
        assert_eq!(stalled.state, ConversionLivenessState::Stalled);
        assert_eq!(stalled.stall_after_seconds, 600);
    }

    #[test]
    fn json_names_the_state_idle_and_threshold_for_every_client() {
        let json = ConversionLiveness::assess(Duration::from_secs(900), STALL_AFTER).to_json();
        assert_eq!(
            json,
            r#"{"state":"stalled","idle_seconds":900,"stall_after_seconds":600,"reason":"no_progress","actions":["keep_waiting","cancel"]}"#
        );
        let healthy = ConversionLiveness::assess(Duration::from_secs(5), STALL_AFTER).to_json();
        assert_eq!(
            healthy,
            r#"{"state":"progressing","idle_seconds":5,"stall_after_seconds":600,"reason":null,"actions":[]}"#
        );
    }

    #[test]
    fn a_job_without_progress_is_measured_from_its_start() {
        let output = tempfile::tempdir().unwrap();
        let started = SystemTime::now() - Duration::from_secs(700);
        let liveness =
            conversion_liveness(output.path(), started, started + Duration::from_secs(700));
        assert_eq!(liveness.state, ConversionLivenessState::Stalled);
        assert_eq!(liveness.idle_seconds, 700);
    }

    #[test]
    fn recent_progress_in_a_job_directory_below_the_root_keeps_the_job_progressing() {
        let output = tempfile::tempdir().unwrap();
        let started = SystemTime::now() - Duration::from_secs(3 * 3600);
        let last = started + Duration::from_secs(3 * 3600 - 30);
        write_log(
            &output.path().join("job-1").join(PROGRESS_LOG_FILE_NAME),
            last,
        );
        let liveness = conversion_liveness(output.path(), started, last + Duration::from_secs(30));
        assert_eq!(liveness.state, ConversionLivenessState::Progressing);
        assert_eq!(liveness.idle_seconds, 30);
    }

    #[test]
    fn stalled_job_recovers_when_progress_resumes() {
        let output = tempfile::tempdir().unwrap();
        let log = output.path().join(PROGRESS_LOG_FILE_NAME);
        let started = SystemTime::now() - Duration::from_secs(3600);
        write_log(&log, started + Duration::from_secs(60));
        let stalled =
            conversion_liveness(output.path(), started, started + Duration::from_secs(1800));
        assert_eq!(stalled.state, ConversionLivenessState::Stalled);
        write_log(&log, started + Duration::from_secs(1795));
        let resumed =
            conversion_liveness(output.path(), started, started + Duration::from_secs(1800));
        assert_eq!(resumed.state, ConversionLivenessState::Progressing);
        assert_eq!(resumed.idle_seconds, 5);
    }

    #[test]
    fn progress_logged_by_a_replaced_job_before_this_start_does_not_count() {
        let output = tempfile::tempdir().unwrap();
        let started = SystemTime::now() - Duration::from_secs(900);
        write_log(
            &output.path().join(PROGRESS_LOG_FILE_NAME),
            started - Duration::from_secs(5),
        );
        let liveness =
            conversion_liveness(output.path(), started, started + Duration::from_secs(900));
        assert_eq!(liveness.state, ConversionLivenessState::Stalled);
        assert_eq!(liveness.idle_seconds, 900);
    }
}
