//! The listening position, playback feedback and listening-generation leases.
use super::{ConversionControl, ForegroundHold, QueueState};

pub(crate) struct GenerationLease<'a> {
    _queue: std::sync::MutexGuard<'a, QueueState>,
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
        if queue.attached {
            queue.activate_deferred(chapter);
        }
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

    /// A chapter of this job finished synthesis; the listening plan may now permit the one after it.
    pub fn chapter_ready(&self, chapter: usize, text_chars: usize) {
        let mut queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        if let Some(plan) = &mut queue.listening {
            plan.observe_chapter_ready(chapter, text_chars);
            self.ready.notify_all();
        }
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
