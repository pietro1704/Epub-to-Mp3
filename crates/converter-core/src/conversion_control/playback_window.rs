//! The playback window: the current source chapter and a few chapters ahead.
use super::ConversionControl;

impl ConversionControl {
    /// Restrict playback conversion to the current source chapter and a small
    /// number of chapters ahead. Unselected work remains pending for navigation.
    pub fn set_playback_window(&self, current_chapter: usize, chapters_ahead: usize) {
        let mut queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        let mut moved = false;
        if let Some(plan) = &mut queue.listening {
            if plan.position.chapter_index != current_chapter {
                let previous = plan.generation;
                let _ = plan.move_to(crate::tts_session::ListeningPosition {
                    version: 2,
                    chapter_index: current_chapter,
                    text_offset: 0,
                    anchor: None,
                });
                moved = plan.generation != previous;
            }
        }
        if moved {
            queue.activate_deferred(current_chapter);
            if queue.selected.contains(&current_chapter)
                && !queue.remaining.contains(&current_chapter)
            {
                queue.remaining.push_front(current_chapter);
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

    /// Streaming playback (a listening plan or a playback window) has priority over other jobs.
    pub fn is_streaming(&self) -> bool {
        let queue = self.queue.lock().unwrap_or_else(|error| error.into_inner());
        queue.listening.is_some() || queue.playback_window.is_some()
    }
}
