//! Where a rebuilt playback queue opens after the app was closed (card
//! RESUME-EXACT-POSITION-ON-REOPEN).
//!
//! A client saves, per book, the chapter that was playing, the time on that chapter's audio and
//! where that audio starts in the chapter text. After a relaunch the queue is rebuilt from the
//! audio kept on disk: it may hold other chapters, in other positions, or a file of the same
//! chapter that starts elsewhere. [`restore_target`] maps the saved place onto that queue and
//! never lets another chapter stand in for it.
use serde::{Deserialize, Serialize};

/// Where the listener stopped in a book.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResumePoint {
    /// The book's own chapter number, never a position in a queue.
    pub chapter_index: i64,
    /// Seconds on the clock of that chapter's audio.
    pub position_seconds: f64,
    /// Where that audio starts in the chapter text, in Unicode scalars (0 for a whole chapter).
    #[serde(default)]
    pub text_offset: i64,
    /// True when the clock was an estimate, as in a streamed listening started inside a chapter.
    #[serde(default)]
    pub estimated: bool,
}

/// One chapter of the rebuilt queue, in queue order.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QueueChapter {
    pub chapter_index: i64,
    /// Where this chapter's audio starts in the chapter text (0 for a whole chapter).
    #[serde(default)]
    pub text_offset: i64,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RestoreRequest {
    /// `None` for a book that was never listened to.
    #[serde(default)]
    pub saved: Option<ResumePoint>,
    /// The chapter the reader shows, used only when nothing was listened to.
    #[serde(default)]
    pub reader_chapter_index: Option<i64>,
    pub queue: Vec<QueueChapter>,
}

/// Where the rebuilt queue opens, paused.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RestoreTarget {
    pub queue_index: usize,
    pub position_seconds: f64,
    /// True when `position_seconds` is the saved time, measured on this queue's own audio.
    pub exact: bool,
}

/// Where the queue of `request` opens, or `None` when it must not be loaded: it is empty, or it
/// lacks the chapter the listener stopped in.
pub fn restore_target(request: &RestoreRequest) -> Option<RestoreTarget> {
    let position = |chapter: i64| {
        request
            .queue
            .iter()
            .position(|queued| queued.chapter_index == chapter)
    };
    let Some(saved) = &request.saved else {
        // Nothing was heard: any start is a first listening.
        if request.queue.is_empty() {
            return None;
        }
        return Some(RestoreTarget {
            queue_index: request.reader_chapter_index.and_then(position).unwrap_or(0),
            position_seconds: 0.0,
            exact: false,
        });
    };
    let same_start = request.queue.iter().position(|queued| {
        queued.chapter_index == saved.chapter_index && queued.text_offset == saved.text_offset
    });
    if let Some(queue_index) = same_start {
        let seconds = saved.position_seconds;
        let known = seconds.is_finite() && seconds >= 0.0;
        return Some(RestoreTarget {
            queue_index,
            position_seconds: if known { seconds } else { 0.0 },
            exact: known && !saved.estimated,
        });
    }
    // The chapter is there but its audio starts elsewhere: the saved time is on another clock.
    position(saved.chapter_index).map(|queue_index| RestoreTarget {
        queue_index,
        position_seconds: 0.0,
        exact: false,
    })
}

/// `{saved?:{chapterIndex, positionSeconds, textOffset?, estimated?}, readerChapterIndex?,
/// queue:[{chapterIndex, textOffset?}]}` in, `{queueIndex, positionSeconds, exact}` or `null` out.
pub fn restore_target_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: RestoreRequest = serde_json::from_str(request_json)?;
    serde_json::to_string(&restore_target(&request))
}

#[cfg(test)]
#[path = "playback_resume_tests.rs"]
mod tests;
