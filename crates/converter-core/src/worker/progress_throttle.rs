//! Per-segment progress is rate limited before it crosses the client boundary.
//! Each forwarded event costs the FFI a JSON encode, a log append and a client
//! callback; a long chapter emits one per segment.
use super::ProgressEvent;
use std::time::{Duration, Instant};

const MINIMUM_INTERVAL: Duration = Duration::from_millis(250);

/// What a client shows from an event, apart from its message, per job.
#[derive(PartialEq)]
struct Shown {
    job_id: String,
    state: String,
    chapter_index: Option<usize>,
    chapters_total: usize,
    chapters_completed: usize,
    whole_percent: i64,
    engine: Option<String>,
    model_id: Option<String>,
    voice: Option<String>,
    fallback_used: bool,
}

impl Shown {
    fn of(event: &ProgressEvent) -> Self {
        Self {
            job_id: event.job_id.clone(),
            state: event.state.clone(),
            chapter_index: event.chapter_index,
            chapters_total: event.chapters_total,
            chapters_completed: event.chapters_completed,
            whole_percent: event.percent.floor() as i64,
            engine: event.engine.clone(),
            model_id: event.model_id.clone(),
            voice: event.voice.clone(),
            fallback_used: event.fallback_used,
        }
    }
}

#[derive(Default)]
pub(super) struct ProgressThrottle {
    last: Option<(Instant, Shown)>,
}

impl ProgressThrottle {
    /// Forward an event when anything a client shows changed (state, chapter,
    /// counters, whole percent, provider or voice), or when 250 ms passed since the
    /// last forwarded one. Repeats of the same running state in between are dropped.
    pub(super) fn admit(&mut self, event: &ProgressEvent, now: Instant) -> bool {
        let shown = Shown::of(event);
        let admitted = event.state != "running"
            || self.last.as_ref().is_none_or(|(at, last)| {
                *last != shown || now.saturating_duration_since(*at) >= MINIMUM_INTERVAL
            });
        if admitted {
            self.last = Some((now, shown));
        }
        admitted
    }
}
