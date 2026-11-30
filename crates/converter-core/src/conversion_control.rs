//! Per-invocation cancellation and dynamic source-chapter scheduling.

use crate::piper::CancellationToken;
use std::collections::VecDeque;
use std::sync::atomic::{AtomicUsize, Ordering};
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

/// Streaming seeks waiting for the first segment of their target, across every job of the process.
static FOREGROUND_SEEKS: AtomicUsize = AtomicUsize::new(0);

/// Longest a background job waits for a streaming seek (a stale hold can never freeze it).
pub(crate) const FOREGROUND_MAX_WAIT: std::time::Duration = std::time::Duration::from_secs(30);

/// Counts one streaming seek as outstanding while it is alive.
struct ForegroundHold;
impl ForegroundHold {
    fn new() -> Self {
        FOREGROUND_SEEKS.fetch_add(1, Ordering::AcqRel);
        Self
    }
}
impl Drop for ForegroundHold {
    fn drop(&mut self) {
        FOREGROUND_SEEKS.fetch_sub(1, Ordering::AcqRel);
    }
}

/// A streaming playback request holds background work from its start until its first segment has
/// been published (dropped then, or when the request ends). Independent of any control, so every
/// client's seek (a new request from a text position, or a chapter change) is served first.
pub(crate) struct StreamingRequestHold(#[allow(dead_code)] ForegroundHold);

pub(crate) fn hold_foreground() -> StreamingRequestHold {
    StreamingRequestHold(ForegroundHold::new())
}

/// Background work (jobs that are not streaming playback) rests while a streaming seek has
/// not produced its first segment yet, so the CPU and the TTS session go to the listener.
/// Cancellation and `max` bound the wait; the browser build has no blocking sleep and skips it.
pub(crate) fn wait_for_foreground(
    streaming: bool,
    cancelled: &dyn Fn() -> bool,
    max: std::time::Duration,
) {
    #[cfg(not(target_arch = "wasm32"))]
    {
        let started = std::time::Instant::now();
        while !streaming
            && FOREGROUND_SEEKS.load(Ordering::Acquire) > 0
            && !cancelled()
            && started.elapsed() < max
        {
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
    }
    #[cfg(target_arch = "wasm32")]
    let _ = (streaming, cancelled, max);
}

#[derive(Default)]
struct QueueState {
    attached: bool,
    pending_priority: Option<usize>,
    remaining: VecDeque<usize>,
    selected: Vec<usize>,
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

pub(crate) struct GenerationLease<'a> {
    _queue: std::sync::MutexGuard<'a, QueueState>,
}

/// Shared only by one conversion invocation and its native control handle.
#[derive(Clone, Default)]
pub struct ConversionControl {
    cancel: CancellationToken,
    queue: Arc<Mutex<QueueState>>,
    ready: Arc<Condvar>,
}

impl ConversionControl {
    pub(crate) fn lease_generation(
        &self,
        generation: Option<u64>,
        chapter: Option<usize>,
    ) -> Result<GenerationLease<'_>, String> {
        let queue = self
            .queue
            .lock()
            .map_err(|_| "Conversion control lock poisoned")?;
        let permitted = chapter.is_none_or(|chapter| {
            queue.listening.as_ref().map_or_else(
                || {
                    queue.playback_window.is_none_or(|(start, ahead)| {
                        chapter >= start && chapter <= start.saturating_add(ahead)
                    })
                },
                |plan| plan.permits(chapter),
            )
        });
        if self.cancel.is_cancelled()
            || !permitted
            || queue.listening.as_ref().map(|plan| plan.generation) != generation
        {
            return Err("Listening generation was replaced or cancelled".into());
        }
        Ok(GenerationLease { _queue: queue })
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

    /// Restrict playback conversion to the current source chapter and a small
    /// number of chapters ahead. Unselected work remains pending for navigation.
    pub fn set_playback_window(&self, current_chapter: usize, chapters_ahead: usize) {
        let mut queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        if let Some(plan) = &mut queue.listening {
            if plan.position.chapter_index != current_chapter {
                let previous = plan.generation;
                let _ = plan.move_to(crate::tts_session::ListeningPosition {
                    version: 2,
                    chapter_index: current_chapter,
                    text_offset: 0,
                    anchor: None,
                });
                if plan.generation != previous
                    && queue.selected.contains(&current_chapter)
                    && !queue.remaining.contains(&current_chapter)
                {
                    queue.remaining.push_front(current_chapter);
                }
            }
        }
        queue.playback_window = Some((current_chapter, chapters_ahead));
        self.ready.notify_all();
    }

    pub fn chapter_is_in_playback_window(&self, chapter_index: usize) -> bool {
        let queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        if let Some(plan) = &queue.listening {
            return plan.permits(chapter_index);
        }
        queue.playback_window.is_none_or(|(start, ahead)| {
            chapter_index >= start && chapter_index <= start.saturating_add(ahead)
        })
    }

    pub(crate) fn requeue(&self, chapter_index: usize) -> Result<(), ConversionControlError> {
        let mut queue = self
            .queue
            .lock()
            .map_err(|_| ConversionControlError::LockPoisoned)?;
        if !queue.remaining.contains(&chapter_index) {
            queue.remaining.push_back(chapter_index);
        }
        self.ready.notify_all();
        Ok(())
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

    /// Keep intent before discovery; once attached, only unstarted selected
    /// source identities can become the next synthesis boundary. While streaming (a listening
    /// plan or a playback window exists) the chapter also preempts the one in progress: that
    /// chapter yields at its next segment boundary and is resumed after this one.
    pub fn prioritize(&self, source_index: usize) -> Result<(), ConversionControlError> {
        let mut queue = self
            .queue
            .lock()
            .map_err(|_| ConversionControlError::LockPoisoned)?;
        if !queue.attached {
            queue.pending_priority = Some(source_index);
            return Ok(());
        }
        if !queue.remaining.contains(&source_index) {
            return Err(ConversionControlError::UnavailableChapter(source_index));
        }
        rotate_to(&mut queue.remaining, source_index);
        // The target must be eligible to be taken, or yielding to it would only stall the
        // job: navigation with a listening plan moves the plan onto it (which also invalidates
        // in-flight generations); with a playback window it must already be inside the window.
        let eligible = if let Some(plan) = &mut queue.listening {
            let _ = plan.move_to(crate::tts_session::ListeningPosition {
                version: 2,
                chapter_index: source_index,
                text_offset: 0,
                anchor: None,
            });
            true
        } else {
            queue.playback_window.is_some_and(|(start, ahead)| {
                source_index >= start && source_index <= start.saturating_add(ahead)
            })
        };
        if eligible {
            queue.urgent = Some(source_index);
            queue.hold = Some((source_index, ForegroundHold::new()));
        }
        self.ready.notify_all();
        Ok(())
    }

    /// Streaming playback (a listening plan or a playback window) has priority over other jobs.
    pub fn is_streaming(&self) -> bool {
        let queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        queue.listening.is_some() || queue.playback_window.is_some()
    }

    /// A segment of `source_index` reached the listener: a seek to it has been served.
    pub fn note_segment_done(&self, source_index: usize) {
        let mut queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        if queue
            .hold
            .as_ref()
            .is_some_and(|(chapter, _)| *chapter == source_index)
        {
            queue.hold = None;
        }
    }

    /// Whether a chapter the user just navigated to must run before `source_index` continues.
    pub fn preempts(&self, source_index: usize) -> bool {
        self.queue
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .urgent
            .is_some_and(|urgent| urgent != source_index)
    }

    pub(crate) fn attach(&self, selected: &[usize]) -> Result<(), ConversionControlError> {
        let mut queue = self
            .queue
            .lock()
            .map_err(|_| ConversionControlError::LockPoisoned)?;
        if queue.attached {
            return Err(ConversionControlError::AlreadyAttached);
        }
        if let Some(priority) = queue.pending_priority {
            if !selected.contains(&priority) {
                return Err(ConversionControlError::UnavailableChapter(priority));
            }
        }
        if let Some(plan) = &queue.listening {
            if !selected.contains(&plan.position.chapter_index) {
                return Err(ConversionControlError::UnavailableChapter(
                    plan.position.chapter_index,
                ));
            }
        }
        queue.selected = selected.to_vec();
        queue.remaining = selected.iter().copied().collect();
        if let Some(priority) = queue.pending_priority.take() {
            rotate_to(&mut queue.remaining, priority);
        }
        queue.attached = true;
        Ok(())
    }

    pub(crate) fn take(&self) -> Result<Option<usize>, ConversionControlError> {
        let mut queue = self
            .queue
            .lock()
            .map_err(|_| ConversionControlError::LockPoisoned)?;
        loop {
            let eligible = queue.remaining.iter().position(|source_index| {
                if let Some(plan) = &queue.listening {
                    return plan.permits(*source_index);
                }
                queue.playback_window.is_none_or(|(start, ahead)| {
                    *source_index >= start && *source_index <= start.saturating_add(ahead)
                })
            });
            if self.cancel.is_cancelled() || (!queue.paused && eligible.is_some()) {
                let taken = eligible.map(|position| queue.remaining.remove(position).unwrap());
                if taken.is_some() && taken == queue.urgent {
                    queue.urgent = None;
                }
                return Ok(taken);
            }
            if queue.remaining.is_empty() {
                return Ok(None);
            }
            queue = self
                .ready
                .wait(queue)
                .map_err(|_| ConversionControlError::LockPoisoned)?;
        }
    }
}

impl ConversionControl {
    /// Bridges that cannot reach the C control (JNI) pin the first listening
    /// position here; a negative offset means "start at the chapter start".
    pub fn start_listening_at(&self, chapter_index: usize, text_offset: i64) -> Result<(), String> {
        let Ok(text_offset) = usize::try_from(text_offset) else {
            return Ok(());
        };
        self.set_listening_position(crate::tts_session::ListeningPosition {
            version: crate::tts_session::CONTRACT_VERSION,
            chapter_index,
            text_offset,
            anchor: None,
        })
    }

    pub fn set_listening_position(
        &self,
        position: crate::tts_session::ListeningPosition,
    ) -> Result<(), String> {
        if self.cancel.is_cancelled() {
            return Err("Conversion cancelled".into());
        }
        let mut queue = self
            .queue
            .lock()
            .map_err(|_| "Conversion control lock poisoned")?;
        let chapter = position.chapter_index;
        if queue.attached && !queue.selected.contains(&chapter) {
            return Err("Listening chapter is outside this job selection".into());
        }
        let previous = queue.listening.as_ref().map(|plan| plan.generation);
        let changed = if let Some(plan) = &mut queue.listening {
            plan.move_to(position).map_err(|error| error.to_string())?
        } else {
            queue.listening = Some(
                crate::tts_session::ListeningPlan::new(position)
                    .map_err(|error| error.to_string())?,
            );
            true
        };
        // A continuation keeps its generation: the chapter is queued, running or done.
        let replaced = changed && previous != queue.listening.as_ref().map(|plan| plan.generation);
        if replaced && queue.attached && !queue.remaining.contains(&chapter) {
            queue.remaining.push_front(chapter);
        }
        if replaced {
            // The listener moved: background work rests until this chapter delivers a segment.
            queue.hold = Some((chapter, ForegroundHold::new()));
        }
        self.ready.notify_all();
        Ok(())
    }

    pub fn playback_feedback(
        &self,
        feedback: &crate::tts_session::PlaybackFeedback,
    ) -> Result<(), String> {
        if self.cancel.is_cancelled() {
            return Err("Conversion cancelled".into());
        }
        let mut queue = self
            .queue
            .lock()
            .map_err(|_| "Conversion control lock poisoned")?;
        queue
            .listening
            .as_mut()
            .ok_or("No listening position selected")?
            .feedback(feedback)
            .map_err(|error| error.to_string())?;
        self.ready.notify_all();
        Ok(())
    }

    pub fn listening_plan(&self) -> Option<crate::tts_session::ListeningPlan> {
        self.queue
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .listening
            .clone()
    }

    pub fn generation_is_current(&self, generation: Option<u64>) -> bool {
        self.listening_plan().as_ref().map(|plan| plan.generation) == generation
    }

    pub fn observe_generation_at(
        &self,
        generation: Option<u64>,
        seconds: f64,
        chars: usize,
    ) -> bool {
        let mut queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        if self.cancel.is_cancelled() || !seconds.is_finite() || seconds <= 0.0 || chars == 0 {
            return false;
        }
        let Some(plan) = queue.listening.as_mut() else {
            return false;
        };
        if generation != Some(plan.generation) {
            return false;
        }
        plan.observe_generation(seconds, chars);
        true
    }
}

fn rotate_to(queue: &mut VecDeque<usize>, source_index: usize) {
    queue.make_contiguous().sort_unstable();
    if let Some(position) = queue.iter().position(|index| *index == source_index) {
        queue.rotate_left(position);
    }
}

/// Tests that start or observe streaming seeks share one process-wide counter: run them one at a time.
#[cfg(test)]
pub(crate) static SEEK_TEST_GATE: Mutex<()> = Mutex::new(());

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pending_priority_rotates_selected_source_order_and_wraps() {
        let control = ConversionControl::new();
        control.prioritize(4).unwrap();
        control.attach(&[0, 2, 4, 6]).unwrap();
        assert_eq!(control.take().unwrap(), Some(4));
        assert_eq!(control.take().unwrap(), Some(6));
        assert_eq!(control.take().unwrap(), Some(0));
        assert_eq!(control.take().unwrap(), Some(2));
        assert_eq!(control.take().unwrap(), None);
    }

    #[test]
    fn priority_changes_only_unstarted_selected_chapters() {
        let control = ConversionControl::new();
        control.attach(&[0, 1, 2, 3]).unwrap();
        assert_eq!(control.take().unwrap(), Some(0));
        control.prioritize(3).unwrap();
        assert_eq!(control.take().unwrap(), Some(3));
        assert_eq!(
            control.prioritize(0),
            Err(ConversionControlError::UnavailableChapter(0))
        );
        assert_eq!(
            control.prioritize(8),
            Err(ConversionControlError::UnavailableChapter(8))
        );
        assert_eq!(control.take().unwrap(), Some(1));
        assert_eq!(control.take().unwrap(), Some(2));
    }

    #[test]
    fn playback_window_holds_distant_chapters_and_moves_with_navigation() {
        let control = ConversionControl::new();
        control.set_playback_window(3, 1);
        control.attach(&[0, 1, 2, 3, 4, 5, 6]).unwrap();
        assert_eq!(control.take().unwrap(), Some(3));
        assert_eq!(control.take().unwrap(), Some(4));

        let waiting = control.clone();
        let (tx, rx) = std::sync::mpsc::channel();
        let worker = std::thread::spawn(move || tx.send(waiting.take().unwrap()).unwrap());
        assert!(rx
            .recv_timeout(std::time::Duration::from_millis(20))
            .is_err());
        control.set_playback_window(5, 1);
        assert_eq!(
            rx.recv_timeout(std::time::Duration::from_secs(1)).unwrap(),
            Some(5)
        );
        worker.join().unwrap();
        assert_eq!(control.take().unwrap(), Some(6));
    }

    #[test]
    fn playback_window_can_reject_an_in_flight_chapter_and_requeue_it() {
        let control = ConversionControl::new();
        control.set_playback_window(0, 1);
        control.attach(&[0, 1, 2]).unwrap();
        assert_eq!(control.take().unwrap(), Some(0));
        assert!(control.chapter_is_in_playback_window(0));

        control.set_playback_window(2, 1);
        assert!(!control.chapter_is_in_playback_window(0));
        control.requeue(0).unwrap();
        assert_eq!(control.take().unwrap(), Some(2));
    }

    #[test]
    fn invalid_pending_target_is_rejected_when_selection_attaches() {
        let control = ConversionControl::new();
        control.prioritize(9).unwrap();
        assert_eq!(
            control.attach(&[0, 1]),
            Err(ConversionControlError::UnavailableChapter(9))
        );
    }

    #[test]
    fn clones_share_cancellation_and_queue_but_other_invocations_do_not() {
        let control = ConversionControl::new();
        let cloned = control.clone();
        cloned.cancel();
        assert!(control.cancellation_token().is_cancelled());
        assert!(!ConversionControl::new().cancellation_token().is_cancelled());
    }

    #[test]
    fn recovery_job_is_owned_safe_and_immutable_after_attach() {
        let control = ConversionControl::new();
        {
            let source = String::from("previous-job");
            control.set_recovery_job(&source).unwrap();
        }
        assert_eq!(control.recover_job().as_deref(), Some("previous-job"));
        assert_eq!(
            control.set_recovery_job("../outside"),
            Err(ConversionControlError::InvalidRecoveryJob)
        );
        control.attach(&[0]).unwrap();
        assert_eq!(
            control.set_recovery_job("other"),
            Err(ConversionControlError::AlreadyAttached)
        );
    }

    #[test]
    fn pausing_after_last_chapter_does_not_block_empty_queue() {
        let control = ConversionControl::new();
        control.attach(&[0]).unwrap();
        assert_eq!(control.take().unwrap(), Some(0));
        control.set_paused(true);
        let cloned = control.clone();
        let (tx, rx) = std::sync::mpsc::channel();
        let waiting = std::thread::spawn(move || tx.send(cloned.take()).unwrap());
        let result = rx.recv_timeout(std::time::Duration::from_secs(1));
        control.set_paused(false);
        waiting.join().unwrap();
        assert_eq!(
            result.expect("empty queue must not wait for resource policy"),
            Ok(None)
        );
    }

    #[test]
    fn a_streaming_seek_holds_background_work_until_its_first_segment() {
        let _serial = SEEK_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
        let streaming = ConversionControl::new();
        streaming.set_playback_window(0, 3);
        streaming.attach(&[0, 1, 2]).unwrap();
        assert_eq!(streaming.take().unwrap(), Some(0));
        assert!(!streaming.preempts(0), "no seek yet");
        streaming.prioritize(2).unwrap();
        assert!(streaming.preempts(0), "the chapter in progress must yield");
        assert!(
            !streaming.preempts(2),
            "the target does not yield to itself"
        );

        // Background work (not streaming) rests until the target produced its first segment.
        let release = streaming.clone();
        let releaser = std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_millis(250));
            release.note_segment_done(2);
        });
        let started = std::time::Instant::now();
        wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
        assert!(started.elapsed() >= std::time::Duration::from_millis(240));
        releaser.join().unwrap();
        let started = std::time::Instant::now();
        wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
        assert!(started.elapsed() < std::time::Duration::from_millis(100));

        // The streaming job itself, cancellation and a dropped control never wait.
        streaming.prioritize(2).unwrap();
        let started = std::time::Instant::now();
        wait_for_foreground(true, &|| false, std::time::Duration::from_secs(5));
        wait_for_foreground(false, &|| true, std::time::Duration::from_secs(5));
        streaming.cancel();
        wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
        assert!(started.elapsed() < std::time::Duration::from_millis(100));
        let dropped = ConversionControl::new();
        dropped.set_playback_window(0, 3);
        dropped.attach(&[0, 1, 2]).unwrap();
        assert_eq!(dropped.take().unwrap(), Some(0));
        dropped.prioritize(1).unwrap();
        drop(dropped);
        let started = std::time::Instant::now();
        wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
        assert!(started.elapsed() < std::time::Duration::from_millis(100));
    }

    #[test]
    fn a_listening_seek_also_holds_background_work_until_its_first_segment() {
        let _serial = SEEK_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
        let position = |chapter| crate::tts_session::ListeningPosition {
            version: 2,
            chapter_index: chapter,
            text_offset: 0,
            anchor: None,
        };
        let control = ConversionControl::new();
        control.set_listening_position(position(0)).unwrap();
        let release = control.clone();
        let releaser = std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_millis(250));
            release.note_segment_done(0);
        });
        let started = std::time::Instant::now();
        wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
        assert!(started.elapsed() >= std::time::Duration::from_millis(240));
        releaser.join().unwrap();
        // The same position again changes nothing and holds nothing.
        control.set_listening_position(position(0)).unwrap();
        let started = std::time::Instant::now();
        wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
        assert!(started.elapsed() < std::time::Duration::from_millis(100));
        // Moving to another chapter holds again, until that chapter delivers a segment.
        control.set_listening_position(position(3)).unwrap();
        control.note_segment_done(0);
        let release = control.clone();
        let releaser = std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_millis(250));
            release.note_segment_done(3);
        });
        let started = std::time::Instant::now();
        wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
        assert!(started.elapsed() >= std::time::Duration::from_millis(240));
        releaser.join().unwrap();
    }

    #[test]
    fn a_seek_outside_the_playback_window_does_not_preempt_or_hold_anything() {
        let _serial = SEEK_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
        let control = ConversionControl::new();
        control.set_playback_window(0, 1);
        control.attach(&[0, 1, 2, 3]).unwrap();
        assert_eq!(control.take().unwrap(), Some(0));
        control.prioritize(3).unwrap();
        assert!(
            !control.preempts(0),
            "an ineligible target would only stall the job"
        );
        let started = std::time::Instant::now();
        wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
        assert!(started.elapsed() < std::time::Duration::from_millis(100));
    }
}
