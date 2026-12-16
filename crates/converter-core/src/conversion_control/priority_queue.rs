//! The source-chapter queue: attach, take, requeue and navigation priority.
use super::{ConversionControl, ConversionControlError, ForegroundHold};
use std::collections::VecDeque;

impl ConversionControl {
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
        queue.activate_deferred(source_index);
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

    /// The job that owns this control has ended (done, failed or cancelled): nothing is left to serve,
    /// so background work must not keep waiting for it.
    pub fn release_foreground(&self) {
        let mut queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        queue.hold = None;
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

    #[cfg(test)]
    pub(crate) fn attach(&self, selected: &[usize]) -> Result<(), ConversionControlError> {
        self.attach_with_deferred(selected, &[])
    }

    /// `deferred` are readable chapters outside `selected`: never generated unless requested.
    pub(crate) fn attach_with_deferred(
        &self,
        selected: &[usize],
        deferred: &[usize],
    ) -> Result<(), ConversionControlError> {
        let known = |chapter: &usize| selected.contains(chapter) || deferred.contains(chapter);
        let mut queue = self
            .queue
            .lock()
            .map_err(|_| ConversionControlError::LockPoisoned)?;
        if queue.attached {
            return Err(ConversionControlError::AlreadyAttached);
        }
        if let Some(priority) = queue.pending_priority {
            if !known(&priority) {
                return Err(ConversionControlError::UnavailableChapter(priority));
            }
        }
        if let Some(plan) = &queue.listening {
            if !known(&plan.position.chapter_index) {
                return Err(ConversionControlError::UnavailableChapter(
                    plan.position.chapter_index,
                ));
            }
        }
        queue.selected = selected.to_vec();
        queue.remaining = selected.iter().copied().collect();
        queue.deferred = deferred
            .iter()
            .copied()
            .filter(|chapter| !selected.contains(chapter))
            .collect();
        let wanted: Vec<usize> = queue
            .listening
            .as_ref()
            .map(|plan| plan.position.chapter_index)
            .into_iter()
            .chain(queue.pending_priority)
            .collect();
        for chapter in wanted {
            queue.activate_deferred(chapter);
        }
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

fn rotate_to(queue: &mut VecDeque<usize>, source_index: usize) {
    queue.make_contiguous().sort_unstable();
    if let Some(position) = queue.iter().position(|index| *index == source_index) {
        queue.rotate_left(position);
    }
}
