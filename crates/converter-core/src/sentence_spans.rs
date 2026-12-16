//! The reader's sentences of a chapter and their estimated audio timing, shared by iOS, macOS
//! and Flutter. The reader highlights one of these sentences while the chapter is narrated.
//!
//! With EPUB markup, use the synthesis text axis and keep block boundaries and abbreviations
//! intact. Plain text retains the reader's rules for hard wraps and leading EPUB identifiers.
//! Offsets count Unicode scalars of the selected chapter text. The end is exclusive.
//!
//! The reader's ids are independent of the synthesis sentence marks in the audio tags.

use serde::{Deserialize, Serialize};
use unicode_segmentation::UnicodeSegmentation;

mod epub;

/// Words per minute of the estimate when no chapter duration is known.
pub const DEFAULT_WORDS_PER_MINUTE: u32 = 200;
const MIN_WORDS_PER_MINUTE: u32 = 60;
const CHARS_PER_WORD: f64 = 5.0;

/// One sentence of a chapter: id `"<chapterIndex>:<ordinal>"`, its trimmed text with single line
/// wraps joined, and its scalar range in the chapter text.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SentenceSpan {
    pub id: String,
    pub text: String,
    pub start_char: usize,
    pub end_char: usize,
}

/// Where a timed sentence starts and ends in the chapter audio, in milliseconds from its start.
/// `sentence_id` is the span the reader highlights for it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TimingEntry {
    pub id: String,
    pub start_ms: i64,
    pub end_ms: i64,
    pub sentence_id: String,
}

/// Where the timing came from.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum TimingSource {
    /// Timestamps the chapter payload carried for each segment.
    Segments,
    /// Each sentence gets a share of the chapter duration proportional to its length.
    WpmEstimate,
    /// No sentence to time.
    Empty,
}

/// A sentence the chapter payload timed itself.
#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TimedSegment {
    #[serde(default)]
    pub id: Option<String>,
    #[serde(default)]
    pub text: String,
    #[serde(default)]
    pub start_ms: Option<i64>,
    #[serde(default)]
    pub end_ms: Option<i64>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct SentenceTimingRequest {
    chapter_index: i64,
    text: String,
    narration_html: Option<String>,
    /// Scalar offset where the audio starts: sentences that end before it are left out.
    #[serde(default)]
    text_offset: usize,
    /// Chapter audio length; 0 or absent estimates it from `wpm`.
    #[serde(default)]
    duration_seconds: f64,
    #[serde(default)]
    wpm: Option<u32>,
    #[serde(default)]
    segments: Vec<TimedSegment>,
    /// A listener asks to start at this scalar offset of audio that begins at `text_offset`.
    seek_text_offset: Option<usize>,
    /// Text the audio covers up to (exclusive) while it still grows; absent for a complete file.
    covered_until_offset: Option<usize>,
}

/// The sentences of a chapter and their timing.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SentenceTiming {
    pub source: TimingSource,
    pub spans: Vec<SentenceSpan>,
    pub timing: Vec<TimingEntry>,
    /// The conversion worker's normalized EPUB text.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub source_text: Option<String>,
    /// Where `seekTextOffset` falls in the audio, in milliseconds. Absent when the audio does not
    /// cover it (it starts later, it has not been synthesized yet) or no sentence time is valid.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub seek_ms: Option<i64>,
}

fn is_break(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\n' | '\r')
}

/// The chapter text with `\r\n` as `\n` and every single `\n` as a space (a `\n\n` pair stays),
/// each scalar with its offset in `text`.
fn joined_wraps(text: &str) -> Vec<(char, usize)> {
    let mut lines = Vec::new();
    let mut scalars = text.chars().enumerate().peekable();
    while let Some((offset, c)) = scalars.next() {
        if c == '\r' && scalars.peek().is_some_and(|(_, next)| *next == '\n') {
            scalars.next();
            lines.push(('\n', offset));
        } else {
            lines.push((c, offset));
        }
    }
    let mut joined = Vec::with_capacity(lines.len());
    let mut index = 0;
    while index < lines.len() {
        let (c, offset) = lines[index];
        if c == '\n' && lines.get(index + 1).is_some_and(|(next, _)| *next == '\n') {
            joined.extend_from_slice(&lines[index..index + 2]);
            index += 2;
            continue;
        }
        joined.push((if c == '\n' { ' ' } else { c }, offset));
        index += 1;
    }
    joined
}

/// How many leading scalars form an EPUB file identifier such as `c34` or `c4H7` on a line of its
/// own, with the line breaks after it (`^[a-z][A-Z0-9][A-Za-z0-9]*\s*(\n|$)`, then any `\n`).
fn leading_artifact(text: &[(char, usize)]) -> usize {
    let at = |index: usize| text.get(index).map(|(c, _)| *c);
    if !at(0).is_some_and(|c| c.is_ascii_lowercase())
        || !at(1).is_some_and(|c| c.is_ascii_uppercase() || c.is_ascii_digit())
    {
        return 0;
    }
    let mut end = 2;
    while at(end).is_some_and(|c| c.is_ascii_alphanumeric()) {
        end += 1;
    }
    let mut spaces = end;
    while at(spaces).is_some_and(char::is_whitespace) {
        spaces += 1;
    }
    let mut stripped = if spaces == text.len() {
        spaces
    } else {
        match (end..spaces).rev().find(|index| at(*index) == Some('\n')) {
            Some(line_break) => line_break + 1,
            None => return 0,
        }
    };
    while at(stripped) == Some('\n') {
        stripped += 1;
    }
    stripped
}

/// The sentences of chapter `chapter_index` in `text`.
pub fn sentence_spans(chapter_index: i64, text: &str) -> Vec<SentenceSpan> {
    spans_on_axis(chapter_index, text, None)
}

fn spans_on_axis(
    chapter_index: i64,
    text: &str,
    paragraph_ends: Option<&[usize]>,
) -> Vec<SentenceSpan> {
    let joined = joined_wraps(text);
    let total = text.chars().count();
    let start = paragraph_ends.map_or_else(|| leading_artifact(&joined), |_| 0);
    let scalars = &joined[start..];
    let source_offset = |index: usize| scalars.get(index).map_or(total, |(_, offset)| *offset);
    let mut spans = Vec::new();
    let mut push = |start: usize, end: usize, end_char: usize| {
        let raw: String = scalars[start..end].iter().map(|(c, _)| c).collect();
        let trimmed = raw.trim();
        if !trimmed.is_empty() {
            spans.push(SentenceSpan {
                id: format!("{chapter_index}:{}", spans.len()),
                text: trimmed.to_string(),
                start_char: source_offset(start),
                end_char,
            });
        }
    };
    let (mut start, mut index) = (0, 0);
    while index < scalars.len() {
        let (c, offset) = scalars[index];
        let paragraph_end =
            paragraph_ends.is_some_and(|ends| ends.binary_search(&(offset + 1)).is_ok());
        let end = if paragraph_end {
            Some(index)
        } else if paragraph_ends.is_some() {
            epub::sentence_end(scalars, start, index)
        } else {
            (matches!(c, '.' | '?' | '!')
                && scalars
                    .get(index + 1)
                    .is_none_or(|(next, _)| is_break(*next)))
            .then_some(index)
        };
        let Some(end) = end else {
            index += 1;
            continue;
        };
        push(start, end + 1, scalars[end].1 + 1);
        index = end + 1;
        while scalars.get(index).is_some_and(|(next, _)| is_break(*next)) {
            index += 1;
        }
        start = index;
    }
    if start < scalars.len() {
        push(start, scalars.len(), total);
    }
    spans
}

/// Spreads `duration_seconds` over `spans` in proportion to their length in characters (grapheme
/// clusters, at least 1 each). Without a duration, each character lasts as long as a fifth of a
/// word at `wpm` words per minute.
pub fn estimate_timing(
    spans: &[SentenceSpan],
    duration_seconds: f64,
    wpm: u32,
) -> Vec<TimingEntry> {
    let lengths: Vec<usize> = spans
        .iter()
        .map(|span| span.text.graphemes(true).count().max(1))
        .collect();
    let total: usize = lengths.iter().sum();
    if total == 0 {
        return Vec::new();
    }
    let total_ms = if duration_seconds > 0.0 {
        duration_seconds * 1000.0
    } else {
        let words = total as f64 / CHARS_PER_WORD;
        words / f64::from(wpm.max(MIN_WORDS_PER_MINUTE)) * 60_000.0
    };
    let mut cursor = 0.0_f64;
    spans
        .iter()
        .zip(lengths)
        .map(|(span, length)| {
            let duration = total_ms * length as f64 / total as f64;
            let entry = TimingEntry {
                id: span.id.clone(),
                start_ms: cursor.round() as i64,
                end_ms: (cursor + duration).round() as i64,
                sentence_id: span.id.clone(),
            };
            cursor += duration;
            entry
        })
        .collect()
}

/// The payload's own segment timing, in start order. Each segment shows the first span whose text
/// holds it or is held by it, else the span at its position.
fn segment_timing(
    chapter_index: i64,
    segments: &[TimedSegment],
    spans: &[SentenceSpan],
) -> Vec<TimingEntry> {
    let mut ordered: Vec<(usize, &TimedSegment)> = segments.iter().enumerate().collect();
    ordered.sort_by_key(|(_, segment)| segment.start_ms.unwrap_or(0));
    ordered
        .into_iter()
        .enumerate()
        .map(|(position, (index, segment))| {
            let id = segment
                .id
                .clone()
                .unwrap_or_else(|| format!("{chapter_index}:{index}"));
            let wanted = segment.text.trim();
            let sentence_id = spans
                .iter()
                .find(|span| {
                    let text = span.text.trim();
                    !wanted.is_empty() && (text.contains(wanted) || wanted.contains(text))
                })
                .or_else(|| spans.get(position))
                .map_or_else(|| id.clone(), |span| span.id.clone());
            let start_ms = segment.start_ms.unwrap_or(0);
            TimingEntry {
                id,
                start_ms,
                end_ms: segment.end_ms.unwrap_or(start_ms),
                sentence_id,
            }
        })
        .collect()
}

/// The sentences of a chapter from `text_offset` on and their timing: the payload's segment
/// timestamps when every segment has both, otherwise an estimate over `duration_seconds`.
pub fn sentence_timing(
    chapter_index: i64,
    text: &str,
    text_offset: usize,
    duration_seconds: f64,
    wpm: u32,
    segments: &[TimedSegment],
) -> SentenceTiming {
    time_spans(
        chapter_index,
        sentence_spans(chapter_index, text),
        text_offset,
        duration_seconds,
        wpm,
        segments,
    )
}

fn time_spans(
    chapter_index: i64,
    mut spans: Vec<SentenceSpan>,
    text_offset: usize,
    duration_seconds: f64,
    wpm: u32,
    segments: &[TimedSegment],
) -> SentenceTiming {
    if text_offset > 0 {
        spans.retain(|span| span.end_char > text_offset);
    }
    let timed = !segments.is_empty()
        && segments
            .iter()
            .all(|segment| segment.start_ms.is_some() && segment.end_ms.is_some());
    let (source, timing) = if spans.is_empty() {
        (TimingSource::Empty, Vec::new())
    } else if timed {
        (
            TimingSource::Segments,
            segment_timing(chapter_index, segments, &spans),
        )
    } else {
        (
            TimingSource::WpmEstimate,
            estimate_timing(&spans, duration_seconds, wpm),
        )
    };
    SentenceTiming {
        source,
        spans,
        timing,
        source_text: None,
        seek_ms: None,
    }
}

/// `{chapterIndex, text, narrationHtml?, textOffset?, durationSeconds?, wpm?, segments?}` in,
/// `{source, spans, timing, sourceText?}` out.
pub fn sentence_timing_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: SentenceTimingRequest = serde_json::from_str(request_json)?;
    let projection = request
        .narration_html
        .as_deref()
        .map(crate::epub::html_to_text_projection)
        .filter(|(text, _, _)| !text.is_empty());
    let spans = match &projection {
        Some((text, paragraphs, _)) => spans_on_axis(request.chapter_index, text, Some(paragraphs)),
        None => sentence_spans(request.chapter_index, &request.text),
    };
    let mut timing = time_spans(
        request.chapter_index,
        spans,
        request.text_offset,
        request.duration_seconds,
        request.wpm.unwrap_or(DEFAULT_WORDS_PER_MINUTE),
        &request.segments,
    );
    timing.source_text = projection.map(|(text, _, _)| text);
    if let Some(seek) = request.seek_text_offset {
        let covered = seek >= request.text_offset
            && request
                .covered_until_offset
                .is_none_or(|until| seek < until);
        if covered {
            timing.seek_ms = timing
                .spans
                .iter()
                .find(|span| span.end_char > seek)
                .and_then(|span| {
                    timing
                        .timing
                        .iter()
                        .find(|entry| entry.sentence_id == span.id)
                })
                .map(|entry| entry.start_ms);
        }
    }
    serde_json::to_string(&timing)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn seek(extra: serde_json::Value) -> Option<i64> {
        let mut request = serde_json::json!({
            "chapterIndex": 0, "text": "Um. Dois. Três. Quatro.", "durationSeconds": 8.0
        });
        request
            .as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        let out: serde_json::Value =
            serde_json::from_str(&sentence_timing_json(&request.to_string()).unwrap()).unwrap();
        out["seekMs"].as_i64()
    }

    #[test]
    fn a_file_from_the_start_covers_any_later_place() {
        assert_eq!(seek(serde_json::json!({})), None);
        assert_eq!(seek(serde_json::json!({"seekTextOffset": 0})), Some(0));
        assert!(seek(serde_json::json!({"seekTextOffset": 10})).unwrap() > 0);
    }

    #[test]
    fn a_file_that_starts_later_does_not_cover_an_earlier_place() {
        assert_eq!(
            seek(serde_json::json!({"textOffset": 10, "seekTextOffset": 4})),
            None
        );
        assert_eq!(
            seek(serde_json::json!({"textOffset": 10, "seekTextOffset": 10})),
            Some(0)
        );
    }

    #[test]
    fn a_growing_file_covers_only_the_text_already_synthesized() {
        let growing = |at| seek(serde_json::json!({"seekTextOffset": at, "coveredUntilOffset": 9}));
        assert!(growing(4).is_some());
        assert_eq!(growing(9), None);
        assert_eq!(growing(15), None);
    }

    #[test]
    fn without_a_valid_sentence_time_there_is_no_seek() {
        assert_eq!(
            seek(serde_json::json!({"text": "", "seekTextOffset": 0})),
            None
        );
    }

    fn ranges(text: &str) -> Vec<(String, usize, usize)> {
        sentence_spans(3, text)
            .into_iter()
            .map(|span| (span.text, span.start_char, span.end_char))
            .collect()
    }

    fn owned(spans: &[(&str, usize, usize)]) -> Vec<(String, usize, usize)> {
        spans
            .iter()
            .map(|(text, start, end)| ((*text).to_string(), *start, *end))
            .collect()
    }

    #[test]
    fn sentences_end_at_punctuation_before_a_break_or_the_end() {
        assert_eq!(
            ranges("Um. Dois? Três!  Quatro 3.5 vezes"),
            owned(&[
                ("Um.", 0, 3),
                ("Dois?", 4, 9),
                ("Três!", 10, 15),
                ("Quatro 3.5 vezes", 17, 33)
            ])
        );
        assert_eq!(sentence_spans(3, "Um. Dois.")[1].id, "3:1");
        assert!(sentence_spans(0, " \n\t ").is_empty());
    }

    #[test]
    fn line_wraps_join_and_offsets_stay_on_the_chapter_text() {
        assert_eq!(
            ranges("Linha\r\nquebrada.\r\n\r\nNovo parágrafo."),
            owned(&[("Linha quebrada.", 0, 16), ("Novo parágrafo.", 20, 35)])
        );
        assert_eq!(
            ranges("Título\n\nTexto."),
            owned(&[("Título\n\nTexto.", 0, 14)])
        );
    }

    #[test]
    fn a_leading_file_identifier_is_skipped() {
        assert_eq!(ranges("c34\n\nTexto."), owned(&[("Texto.", 5, 11)]));
        assert_eq!(ranges("c4H7  \n\n\nTexto."), owned(&[("Texto.", 8, 15)]));
        assert_eq!(ranges("c34\nTexto."), owned(&[("c34 Texto.", 0, 10)]));
        assert_eq!(ranges("Abc\n\nTexto."), owned(&[("Abc\n\nTexto.", 0, 11)]));
        assert!(sentence_spans(1, "c60").is_empty());
    }

    #[test]
    fn estimate_shares_the_duration_by_length() {
        let spans = sentence_spans(0, "Um. Dois.");
        let timing = estimate_timing(&spans, 1.0, 200);
        assert_eq!((timing[0].start_ms, timing[0].end_ms), (0, 375));
        assert_eq!((timing[1].start_ms, timing[1].end_ms), (375, 1000));
        let unknown = estimate_timing(&spans, 0.0, 10);
        assert_eq!(unknown[1].end_ms, 1600);
    }

    #[test]
    fn segments_time_the_spans_that_hold_them() {
        let segment = |id: Option<&str>, text: &str, start: i64, end: i64| TimedSegment {
            id: id.map(str::to_string),
            text: text.to_string(),
            start_ms: Some(start),
            end_ms: Some(end),
        };
        let timing = sentence_timing(
            2,
            "Primeira frase. Segunda frase.",
            0,
            0.0,
            200,
            &[
                segment(Some("b"), "Segunda", 500, 900),
                segment(None, "", 0, 500),
            ],
        );
        assert_eq!(timing.source, TimingSource::Segments);
        assert_eq!(timing.timing[0].id, "2:1");
        assert_eq!(timing.timing[0].sentence_id, "2:0");
        assert_eq!(
            (
                timing.timing[1].id.as_str(),
                timing.timing[1].sentence_id.as_str()
            ),
            ("b", "2:1")
        );
        let untimed = TimedSegment {
            start_ms: None,
            ..segment(None, "x", 0, 1)
        };
        let estimate = sentence_timing(2, "Primeira frase.", 0, 2.0, 200, &[untimed]);
        assert_eq!(estimate.source, TimingSource::WpmEstimate);
        assert_eq!(
            sentence_timing(2, "", 0, 2.0, 200, &[]).source,
            TimingSource::Empty
        );
    }

    #[test]
    fn a_text_offset_drops_the_sentences_already_heard() {
        let timing = sentence_timing(0, "Um. Dois. Três.", 4, 3.0, 200, &[]);
        assert_eq!(
            timing
                .spans
                .iter()
                .map(|span| span.id.as_str())
                .collect::<Vec<_>>(),
            ["0:1", "0:2"]
        );
        assert_eq!(timing.timing[1].end_ms, 3000);
    }
}
