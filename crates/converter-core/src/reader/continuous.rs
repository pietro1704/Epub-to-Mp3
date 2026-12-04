//! Continuous (whole-book) scroll model shared by every reader client.
//!
//! Clients never mount the whole book: they mount a sliding window of chapters and ask this model
//! which chapters to keep, what chapter/offset the viewport top is in, and where to scroll for
//! narration follow. Lengths are in points (any consistent unit); everything is pure and
//! deterministic. `heights` is indexed by chapter number, `None` (or past the end) means the
//! chapter is not measured yet and `estimate` stands in for it.
//!
//! JSON contract of [`scroll_plan_json`] (`op` selects the function, fields are camelCase):
//! - `plan_window`: `{chapterCount, position:{chapter,offset}, heights, estimate, viewport, radius?}`
//!   -> `{window:{first,last}|null}`
//! - `resolve`: `{window, heights, estimate, windowOffset}` -> `{position:{chapter,offset}}`
//! - `window_offset`: `{window, heights, estimate, position}` -> `{windowOffset: number|null}`
//! - `rebase`: `{oldWindow, newWindow, heights, estimate, windowOffset}` -> `{windowOffset}`
//! - `follow`: `{chapterCount, window, heights, estimate, viewport, windowOffset, playing,
//!   userScrolledRecently}` -> `{action:"hold"}` or
//!   `{action:"scroll_to", window, windowOffset, position}`
//! - `layout`: `{layout}` -> `{layout, scrollsAcrossChapters}` (accepts `chapterScrolling` too)
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

/// A mounted window never holds more chapters than this, so memory stays bounded on small devices.
pub const MAX_WINDOW_CHAPTERS: usize = 5;
const DEFAULT_RADIUS: usize = 1;
/// Distance, in viewports, kept mounted past the visible edge so a fling never meets a gap.
const LOOKAHEAD_VIEWPORTS: f64 = 1.5;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReaderLayout {
    Paginated,
    /// The whole book as one continuous scroll.
    Scrolling,
    /// One scroll per chapter.
    ChapterScrolling,
}

impl ReaderLayout {
    /// Accepts the snake_case wire form and the camelCase raw values Swift persists.
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "paginated" => Some(Self::Paginated),
            "scrolling" => Some(Self::Scrolling),
            "chapter_scrolling" | "chapterScrolling" => Some(Self::ChapterScrolling),
            _ => None,
        }
    }

    pub fn scrolls_across_chapters(self) -> bool {
        self == Self::Scrolling
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct ScrollPosition {
    pub chapter: usize,
    pub offset: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScrollWindow {
    pub first: usize,
    pub last: usize,
}

impl ScrollWindow {
    pub fn contains(self, chapter: usize) -> bool {
        (self.first..=self.last).contains(&chapter)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(tag = "action", rename_all = "snake_case")]
pub enum FollowAction {
    Hold,
    ScrollTo {
        window: ScrollWindow,
        #[serde(rename = "windowOffset")]
        window_offset: f64,
        position: ScrollPosition,
    },
}

fn sanitized(value: f64) -> f64 {
    if value.is_finite() && value > 0.0 {
        value
    } else {
        0.0
    }
}

fn height(heights: &[Option<f64>], chapter: usize, estimate: f64) -> f64 {
    match heights.get(chapter).copied().flatten() {
        Some(measured) => sanitized(measured),
        None => sanitized(estimate),
    }
}

fn span(heights: &[Option<f64>], estimate: f64, from: usize, to_inclusive: usize) -> f64 {
    (from..=to_inclusive)
        .map(|chapter| height(heights, chapter, estimate))
        .sum()
}

/// Chapters to keep mounted around `position`: those the viewport touches, `radius` neighbours
/// each side, extended until a viewport and a half is covered past each visible edge, capped at
/// [`MAX_WINDOW_CHAPTERS`] (trimmed from the side away from the viewport top).
pub fn plan_window(
    chapter_count: usize,
    position: ScrollPosition,
    heights: &[Option<f64>],
    estimate: f64,
    viewport: f64,
    radius: Option<usize>,
) -> Option<ScrollWindow> {
    if chapter_count == 0 {
        return None;
    }
    let viewport = sanitized(viewport);
    let current = position.chapter.min(chapter_count - 1);
    let offset = sanitized(position.offset);
    let (mut first, mut last) = (current, current);
    // Chapters the viewport touches.
    let mut visible_below = height(heights, current, estimate) - offset;
    while visible_below < viewport && last + 1 < chapter_count {
        last += 1;
        visible_below += height(heights, last, estimate);
    }
    let radius = radius.unwrap_or(DEFAULT_RADIUS);
    let (visible_first, visible_last) = (first, last);
    first = first.saturating_sub(radius);
    last = (last + radius).min(chapter_count - 1);
    // Keep a lookahead of whole viewports on both sides while the cap allows.
    let want = viewport * LOOKAHEAD_VIEWPORTS;
    while last + 1 < chapter_count
        && last - first + 1 < MAX_WINDOW_CHAPTERS
        && span(heights, estimate, visible_last + 1, last) < want
    {
        last += 1;
    }
    while first > 0
        && last - first + 1 < MAX_WINDOW_CHAPTERS
        && span(heights, estimate, first, visible_first.saturating_sub(1)) + offset < want
    {
        first -= 1;
    }
    // Cap: the visible chapters always stay; trim the far side first, then the near one.
    while last - first + 1 > MAX_WINDOW_CHAPTERS {
        if last > visible_last && (last - visible_last) >= (visible_first - first) {
            last -= 1;
        } else if first < visible_first {
            first += 1;
        } else {
            last -= 1;
        }
    }
    Some(ScrollWindow { first, last })
}

/// The chapter at the viewport top and the offset inside it, for an offset from the window top.
/// An offset on a boundary belongs to the next chapter; past the end clamps to the last chapter's
/// end; negative clamps to the first chapter's start.
pub fn resolve(
    window: ScrollWindow,
    heights: &[Option<f64>],
    estimate: f64,
    window_offset: f64,
) -> ScrollPosition {
    let mut remaining = sanitized(window_offset);
    for chapter in window.first..=window.last {
        let chapter_height = height(heights, chapter, estimate);
        if remaining < chapter_height || chapter == window.last {
            return ScrollPosition {
                chapter,
                offset: remaining.min(chapter_height),
            };
        }
        remaining -= chapter_height;
    }
    ScrollPosition {
        chapter: window.last,
        offset: 0.0,
    }
}

/// Inverse of [`resolve`]; `None` when the chapter is not in the window.
pub fn window_offset(
    window: ScrollWindow,
    heights: &[Option<f64>],
    estimate: f64,
    position: ScrollPosition,
) -> Option<f64> {
    if !window.contains(position.chapter) {
        return None;
    }
    let before = if position.chapter > window.first {
        span(heights, estimate, window.first, position.chapter - 1)
    } else {
        0.0
    };
    let chapter_height = height(heights, position.chapter, estimate);
    Some(before + sanitized(position.offset).min(chapter_height))
}

/// The offset in `new_window` that keeps on screen what `window_offset` showed in `old_window`,
/// so prepending or dropping chapters never makes the text jump. A viewport top whose chapter was
/// dropped lands on the nearest chapter edge of the new window.
pub fn rebase(
    old_window: ScrollWindow,
    new_window: ScrollWindow,
    heights: &[Option<f64>],
    estimate: f64,
    window_offset_in_old: f64,
) -> f64 {
    let position = resolve(old_window, heights, estimate, window_offset_in_old);
    if let Some(offset) = window_offset(new_window, heights, estimate, position) {
        return offset;
    }
    if position.chapter < new_window.first {
        0.0
    } else {
        span(heights, estimate, new_window.first, new_window.last)
    }
}

/// Whether narration follow should scroll. The user's deliberate scroll or page turn wins
/// (`user_scrolled_recently`; the client keeps its own resume policy), and a line already inside
/// the viewport needs no scroll. The target line lands a third of a viewport from the top; a
/// playing chapter outside the window returns the window to mount first.
#[allow(clippy::too_many_arguments)]
pub fn follow_target(
    chapter_count: usize,
    window: ScrollWindow,
    heights: &[Option<f64>],
    estimate: f64,
    viewport: f64,
    window_offset_now: f64,
    playing: ScrollPosition,
    user_scrolled_recently: bool,
) -> FollowAction {
    if user_scrolled_recently || chapter_count == 0 {
        return FollowAction::Hold;
    }
    let viewport = sanitized(viewport);
    let playing = ScrollPosition {
        chapter: playing.chapter.min(chapter_count - 1),
        offset: sanitized(playing.offset),
    };
    if let Some(line) = window_offset(window, heights, estimate, playing) {
        let top = sanitized(window_offset_now);
        if line >= top && line <= top + viewport * 0.9 {
            return FollowAction::Hold;
        }
        return FollowAction::ScrollTo {
            window,
            window_offset: (line - viewport / 3.0).max(0.0),
            position: playing,
        };
    }
    let Some(target) = plan_window(chapter_count, playing, heights, estimate, viewport, None)
    else {
        return FollowAction::Hold;
    };
    let line = window_offset(target, heights, estimate, playing).unwrap_or(0.0);
    FollowAction::ScrollTo {
        window: target,
        window_offset: (line - viewport / 3.0).max(0.0),
        position: playing,
    }
}

fn field<T: serde::de::DeserializeOwned>(request: &Value, name: &str) -> Result<T, String> {
    serde_json::from_value(request.get(name).cloned().unwrap_or(Value::Null))
        .map_err(|error| format!("invalid `{name}`: {error}"))
}

fn heights_of(request: &Value) -> Result<Vec<Option<f64>>, String> {
    if request.get("heights").is_none() {
        return Ok(Vec::new());
    }
    field(request, "heights")
}

fn estimate_of(request: &Value) -> f64 {
    request
        .get("estimate")
        .and_then(Value::as_f64)
        .unwrap_or(0.0)
}

/// JSON entry point behind the FFI and WASM exports. See the module docs for the contract.
pub fn scroll_plan_json(request: &str) -> Result<String, String> {
    let request: Value = serde_json::from_str(request).map_err(|error| error.to_string())?;
    let op = request
        .get("op")
        .and_then(Value::as_str)
        .ok_or("missing `op`")?;
    let (heights, estimate) = (heights_of(&request)?, estimate_of(&request));
    let reply = match op {
        "layout" => {
            let name: String = field(&request, "layout")?;
            let layout = ReaderLayout::parse(&name).ok_or("unknown layout")?;
            json!({"layout": layout, "scrollsAcrossChapters": layout.scrolls_across_chapters()})
        }
        "plan_window" => {
            let radius = request
                .get("radius")
                .and_then(Value::as_u64)
                .map(|value| value as usize);
            let count: usize = field(&request, "chapterCount")?;
            let viewport = request.get("viewport").and_then(Value::as_f64);
            let window = plan_window(
                count,
                field(&request, "position")?,
                &heights,
                estimate,
                viewport.unwrap_or(0.0),
                radius,
            );
            json!({ "window": window })
        }
        "resolve" => {
            let window = field(&request, "window")?;
            let offset: f64 = field(&request, "windowOffset")?;
            json!({"position": resolve(window, &heights, estimate, offset)})
        }
        "window_offset" => json!({"windowOffset": window_offset(
            field(&request, "window")?, &heights, estimate, field(&request, "position")?)}),
        "rebase" => json!({"windowOffset": rebase(
            field(&request, "oldWindow")?, field(&request, "newWindow")?, &heights, estimate,
            field(&request, "windowOffset")?)}),
        "follow" => serde_json::to_value(follow_target(
            field(&request, "chapterCount")?,
            field(&request, "window")?,
            &heights,
            estimate,
            request
                .get("viewport")
                .and_then(Value::as_f64)
                .unwrap_or(0.0),
            request
                .get("windowOffset")
                .and_then(Value::as_f64)
                .unwrap_or(0.0),
            field(&request, "playing")?,
            request
                .get("userScrolledRecently")
                .and_then(Value::as_bool)
                .unwrap_or(false),
        ))
        .map_err(|error| error.to_string())?,
        other => return Err(format!("unknown op `{other}`")),
    };
    Ok(reply.to_string())
}
