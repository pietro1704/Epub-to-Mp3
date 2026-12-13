//! Per-invocation cancellation and dynamic source-chapter scheduling.

mod foreground;
mod listening;
mod playback_window;
mod priority_queue;
#[cfg(test)]
mod tests;

use crate::piper::CancellationToken;
use foreground::ForegroundHold;
pub(crate) use foreground::{hold_foreground, wait_for_foreground, FOREGROUND_MAX_WAIT};
use std::collections::VecDeque;
use std::sync::{Arc, Condvar, Mutex};
use thiserror::Error;

#[derive(Debug, Error, PartialEq, Eq)]
pub enum ConversionControlError {
    #[error("source chapter {0} is not selected or has already started")]
    UnavailableChapter(usize),
    #[error("conversion control queue is already attached")]
    AlreadyAttached,
    #[error("conversion control lock poisoned")]
    LockPoisoned,
    #[error("invalid recovery job ID")]
    InvalidRecoveryJob,
}

#[derive(Default)]
struct QueueState {
    attached: bool,
    pending_priority: Option<usize>,
    remaining: VecDeque<usize>,
    selected: Vec<usize>,
    /// Readable chapters outside the job selection. Generated only once the listener asks for one.
    deferred: Vec<usize>,
    /// How many deferred chapters were asked for; they join the job's progress total.
    activated: usize,
    paused: bool,
    recovery_job: Option<String>,
    playback_window: Option<(usize, usize)>,
    listening: Option<crate::tts_session::ListeningPlan>,
    /// A chapter the user just navigated to while streaming: whatever else is in flight yields
    /// at its next segment boundary until this chapter is taken.
    urgent: Option<usize>,
    /// Keeps other jobs resting until the urgent chapter has produced its first segment.
    hold: Option<(usize, ForegroundHold)>,
}

/// Shared only by one conversion invocation and its native control handle.
#[derive(Clone, Default)]
pub struct ConversionControl {
    cancel: CancellationToken,
    queue: Arc<Mutex<QueueState>>,
    ready: Arc<Condvar>,
}

impl QueueState {
    /// Moves a deferred chapter into the selection and queues it. False when it is not deferred.
    fn activate_deferred(&mut self, chapter: usize) -> bool {
        let Some(position) = self.deferred.iter().position(|index| *index == chapter) else {
            return false;
        };
        self.deferred.remove(position);
        self.selected.push(chapter);
        self.activated += 1;
        if !self.remaining.contains(&chapter) {
            self.remaining.push_back(chapter);
        }
        true
    }
}

impl ConversionControl {
    /// Chapters outside the original selection that the listener has since asked for.
    pub fn activated_chapters(&self) -> usize {
        self.queue
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .activated
    }

    pub fn new() -> Self {
        Self::default()
    }

    pub fn cancellation_token(&self) -> CancellationToken {
        self.cancel.clone()
    }

    pub fn cancel(&self) {
        // Synchronize the flag with wait registration to avoid a lost wakeup.
        let mut queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        queue.hold = None;
        self.cancel.cancel();
        self.ready.notify_all();
    }

    /// Adapter-supplied resource/network gating; no policy thresholds live here.
    pub fn set_paused(&self, paused: bool) {
        let mut queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        queue.paused = paused;
        if !paused {
            self.ready.notify_all();
        }
    }

    pub fn set_recovery_job(&self, source_job_id: &str) -> Result<(), ConversionControlError> {
        if source_job_id.is_empty()
            || matches!(source_job_id, "." | "..")
            || source_job_id.contains(['/', '\\', '\0'])
        {
            return Err(ConversionControlError::InvalidRecoveryJob);
        }
        let mut queue = self
            .queue
            .lock()
            .map_err(|_| ConversionControlError::LockPoisoned)?;
        if queue.attached {
            return Err(ConversionControlError::AlreadyAttached);
        }
        queue.recovery_job = Some(source_job_id.to_owned());
        Ok(())
    }

    pub fn recover_job(&self) -> Option<String> {
        self.queue
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .recovery_job
            .clone()
    }
}

/// Tests that start or observe streaming seeks share one process-wide counter: run them one at a time.
#[cfg(test)]
pub(crate) static SEEK_TEST_GATE: Mutex<()> = Mutex::new(());
