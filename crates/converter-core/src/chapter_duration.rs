//! Pre-synthesis chapter duration estimates shared across iOS, macOS, Flutter and web.
//!
//! Text-backed chapters use the iPhone reader's 200 WPM baseline (`words / 200 * 60` = 0.3 s/word).
//! When only a Unicode scalar count is available (such as a queued progress snapshot without full
//! text), the fallback uses 15 scalars/s so every client still produces the exact same number.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// Canonical words-per-minute baseline when chapter text is available (iPhone 16e reference).
pub const SPEECH_WORDS_PER_MINUTE: f64 = 200.0;

/// Canonical Unicode scalars per second when only a character count is available.
pub const SPEECH_SCALARS_PER_SECOND: f64 = 15.0;

/// Estimated audio duration in seconds at 1.0x speed for `text`.
pub fn estimate_text_seconds(text: &str) -> f64 {
    let words = text.split_whitespace().count();
    if words == 0 {
        return 0.0;
    }
    (words as f64) / SPEECH_WORDS_PER_MINUTE * 60.0
}

/// Estimated audio duration in seconds at 1.0x speed for the suffix of `text` starting at
/// `text_offset` Unicode scalar values.
pub fn estimate_text_from_offset_seconds(text: &str, text_offset: usize) -> f64 {
    if text_offset == 0 {
        return estimate_text_seconds(text);
    }
    match text.char_indices().nth(text_offset) {
        Some((byte_index, _)) => estimate_text_seconds(&text[byte_index..]),
        None => 0.0,
    }
}

/// Estimated audio duration in seconds at 1.0x speed from Unicode scalar counts when the text
/// itself is unavailable.
pub fn estimate_chars_seconds(chars: usize, text_offset: usize) -> f64 {
    let remaining = chars.saturating_sub(text_offset);
    if remaining == 0 {
        return 0.0;
    }
    (remaining as f64) / SPEECH_SCALARS_PER_SECOND
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct EstimateRequest {
    chapters: Vec<ChapterInput>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ChapterInput {
    #[serde(default)]
    index: i64,
    #[serde(default)]
    text: Option<String>,
    #[serde(default)]
    chars: Option<usize>,
    #[serde(default)]
    text_offset: usize,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct EstimateResponse {
    seconds: Vec<f64>,
    by_index: BTreeMap<String, f64>,
}

/// JSON boundary for `{chapters: [{index?, text?, chars?, textOffset?}]}` ->
/// `{seconds: [f64, ...], byIndex: {"<index>": f64}}`.
pub fn chapter_duration_estimates_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: EstimateRequest = serde_json::from_str(request_json)?;
    let mut seconds = Vec::with_capacity(request.chapters.len());
    let mut by_index = BTreeMap::new();
    for chapter in request.chapters {
        let estimate = match chapter.text {
            Some(ref text) => estimate_text_from_offset_seconds(text, chapter.text_offset),
            None => chapter
                .chars
                .map(|chars| estimate_chars_seconds(chars, chapter.text_offset))
                .unwrap_or(0.0),
        };
        seconds.push(estimate);
        by_index.insert(chapter.index.to_string(), estimate);
    }
    serde_json::to_string(&EstimateResponse { seconds, by_index })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    #[test]
    fn text_estimate_matches_200_wpm_baseline() {
        let two_hundred = vec!["palavra"; 200].join(" ");
        assert_eq!(estimate_text_seconds(&two_hundred), 60.0);
        assert!((estimate_text_seconds("nota de rodapé") - 0.9).abs() < 1e-9);
        assert_eq!(estimate_text_seconds(""), 0.0);
        assert_eq!(estimate_text_seconds("   \n\t  "), 0.0);
    }

    #[test]
    fn text_offset_slices_by_unicode_scalars() {
        // "olá mundo novo" -> "olá " is 4 Unicode scalars, leaving 2 words (0.6 s).
        assert!((estimate_text_from_offset_seconds("olá mundo novo", 4) - 0.6).abs() < 1e-9);
        assert_eq!(estimate_text_from_offset_seconds("olá", 99), 0.0);
    }

    #[test]
    fn chars_fallback_uses_remaining_scalars() {
        assert_eq!(estimate_chars_seconds(1500, 0), 100.0);
        assert_eq!(estimate_chars_seconds(1500, 300), 80.0);
        assert_eq!(estimate_chars_seconds(100, 200), 0.0);
    }

    #[test]
    fn json_boundary_estimates_from_word_counts_without_text() {
        // Clients send the narrated word count instead of the chapter text; `words`
        // already covers only the narrated suffix, so `textOffset` does not apply to it.
        let input = json!({
            "chapters": [
                {"index": 0, "words": 200},
                {"index": 2, "words": 2, "chars": 9999, "textOffset": 4},
                {"index": 3, "words": 0, "chars": 1500}
            ]
        });
        let raw = chapter_duration_estimates_json(&input.to_string()).unwrap();
        let parsed: Value = serde_json::from_str(&raw).unwrap();
        let seconds: Vec<f64> = parsed["seconds"]
            .as_array()
            .unwrap()
            .iter()
            .map(|value| value.as_f64().unwrap())
            .collect();
        assert_eq!(seconds.len(), 3);
        assert_eq!(seconds[0], 60.0);
        assert!((seconds[1] - 0.6).abs() < 1e-9, "{seconds:?}");
        assert_eq!(seconds[2], 0.0);
    }

    #[test]
    fn json_boundary_prefers_text_and_indexes_canonically() {
        let input = json!({
            "chapters": [
                {"index": 0, "text": vec!["palavra"; 200].join(" "), "chars": 9999},
                {"index": 3, "chars": 1500, "textOffset": 300},
                {"index": 4}
            ]
        });
        let raw = chapter_duration_estimates_json(&input.to_string()).unwrap();
        let parsed: Value = serde_json::from_str(&raw).unwrap();
        assert_eq!(
            parsed,
            json!({
                "seconds": [60.0, 80.0, 0.0],
                "byIndex": {"0": 60.0, "3": 80.0, "4": 0.0}
            })
        );
    }
}
