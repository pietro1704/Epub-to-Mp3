//! Rules for the saved reading position, shared by every client (card
//! READING-POSITION-LOST-ON-RETURN).
//!
//! A reader that is still loading, reparsing its book or restoring the saved place only holds
//! its defaults (chapter 0, offset 0). Writing those defaults back replaces where the user
//! actually stopped, so the next return opens the first chapter. A client therefore asks
//! [`decide_save`] before every write and [`restore_target`] before it applies a saved
//! position to a freshly parsed book.
use serde::{Deserialize, Serialize};

/// A chapter index the client wants to write or has read back.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PositionChapter {
    pub chapter_index: i64,
}

/// What a client sends before it writes a position.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveRequest {
    /// Whether the saved position has already been applied (or none existed) for this open.
    pub restore_resolved: bool,
    pub candidate: PositionChapter,
    /// Chapters in the parsed book, when it is parsed.
    #[serde(default)]
    pub chapter_count: Option<i64>,
}

/// Why a write is refused.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum SaveReason {
    Accepted,
    RestorePending,
    OutOfRange,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveDecision {
    pub write: bool,
    pub reason: SaveReason,
}

/// Whether the position in `request` may replace the saved one.
pub fn decide_save(request: &SaveRequest) -> SaveDecision {
    let decision = |write, reason| SaveDecision { write, reason };
    if !request.restore_resolved {
        return decision(false, SaveReason::RestorePending);
    }
    let chapter = request.candidate.chapter_index;
    let past_end = request.chapter_count.is_some_and(|count| chapter >= count);
    if chapter < 0 || past_end {
        return decision(false, SaveReason::OutOfRange);
    }
    decision(true, SaveReason::Accepted)
}

/// What a client sends to apply a saved position to a parsed book.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RestoreRequest {
    pub saved_chapter_index: i64,
    pub chapter_count: i64,
}

/// Where the reader opens. `exact` is false when the saved chapter no longer exists, so the
/// saved offset inside it must not be applied.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RestoreTarget {
    pub chapter_index: i64,
    pub exact: bool,
}

/// The chapter to open for a saved chapter, or `None` for a book with no chapters.
pub fn restore_target(request: &RestoreRequest) -> Option<RestoreTarget> {
    if request.chapter_count <= 0 {
        return None;
    }
    let last = request.chapter_count - 1;
    let chapter_index = request.saved_chapter_index.clamp(0, last);
    Some(RestoreTarget {
        chapter_index,
        exact: chapter_index == request.saved_chapter_index,
    })
}

/// `{restoreResolved, candidate:{chapterIndex}, chapterCount?}` in, `{write, reason}` out.
pub fn decide_save_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: SaveRequest = serde_json::from_str(request_json)?;
    serde_json::to_string(&decide_save(&request))
}

/// `{savedChapterIndex, chapterCount}` in, `{chapterIndex, exact}` or `null` out.
pub fn restore_target_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: RestoreRequest = serde_json::from_str(request_json)?;
    serde_json::to_string(&restore_target(&request))
}

#[cfg(test)]
#[path = "reading_position_tests.rs"]
mod tests;
