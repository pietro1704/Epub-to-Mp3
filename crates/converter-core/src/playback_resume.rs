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
    // What the Apple clients did until this card: the saved (else the reader's) chapter when it is
    // queued, else the first chapter there is, always from its start.
    if request.queue.is_empty() {
        return None;
    }
    let wanted = request
        .saved
        .as_ref()
        .map(|saved| saved.chapter_index)
        .or(request.reader_chapter_index);
    let queue_index = wanted
        .and_then(|chapter| {
            request
                .queue
                .iter()
                .position(|queued| queued.chapter_index == chapter)
        })
        .unwrap_or(0);
    Some(RestoreTarget {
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
