//! Sentence marks for the browser's Piper voice, with the native engine's rules.
use std::collections::HashMap;
use wasm_bindgen::prelude::*;

/// The native engine's own source, so both clients match sentences the same way.
#[allow(dead_code)]
#[path = "../../../native/vendor/piper-rs/src/marks.rs"]
pub(crate) mod rules;

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct Request {
    text: String,
    phonemes: Vec<String>,
    phoneme_ids: Vec<i64>,
    phoneme_id_map: HashMap<String, Vec<i64>>,
    durations: Vec<f32>,
    samples: usize,
    sample_rate: u32,
}

fn marks(request: &Request) -> Option<Vec<(usize, f64)>> {
    if request.durations.len() != request.phoneme_ids.len() {
        return None;
    }
    let (mut symbols, mut positions) = (Vec::new(), Vec::new());
    let mut next = 0;
    for phoneme in &request.phonemes {
        let Some(&id) = request
            .phoneme_id_map
            .get(phoneme)
            .and_then(|ids| ids.first())
        else {
            continue;
        };
        // Separators (BOS, PAD, EOS) never appear as phonemes, so the next hit is this symbol.
        let at = next
            + request
                .phoneme_ids
                .get(next..)?
                .iter()
                .position(|&v| v == id)?;
        symbols.push(phoneme.chars().next()?);
        positions.push(at);
        next = at + 1;
    }
    Some(rules::marks_at(
        &request.text,
        &symbols,
        &positions,
        &request.durations,
        request.samples,
        request.sample_rate,
    ))
}

/// Marks as `[{"sourceOffset":n,"audioStart":s}]`: scalar offsets in `text`, seconds in the
/// encoded MP3. Anything that cannot be matched safely gives `[]`.
#[wasm_bindgen]
pub fn piper_sentence_marks_json_v1(request: &str) -> String {
    let marks: Vec<_> = serde_json::from_str(request)
        .ok()
        .and_then(|request| marks(&request))
        .unwrap_or_default()
        .into_iter()
        .map(|(offset, seconds)| {
            serde_json::json!({
                "sourceOffset": offset,
                "audioStart": converter_core::tts_session::encoded_mark_seconds(seconds),
            })
        })
        .collect();
    serde_json::Value::Array(marks).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    #[test]
    fn marks_follow_the_browser_phonemizer_layout_of_concatenated_sentences() {
        // The wasm phonemizer wraps each sentence as `^ _ (symbol _)* $`.
        let ids = [1, 0, 10, 0, 11, 0, 2, 1, 0, 12, 0, 11, 0, 2];
        let request = json!({
            "text": "Oi. Tchau.", "phonemes": ["a", ".", "b", "."], "phonemeIds": ids,
            "phonemeIdMap": {"^": [1], "_": [0], "$": [2], "a": [10], ".": [11], "b": [12]},
            "durations": vec![2.0; ids.len()], "samples": 2 * ids.len() * 256, "sampleRate": 22_050,
        });
        let marks: Value =
            serde_json::from_str(&piper_sentence_marks_json_v1(&request.to_string())).unwrap();
        assert_eq!(marks[0]["sourceOffset"], 4);
        let expected = (2 * 9 * 256) as f64 / 22_050.0 + 1057.0 / 24_000.0;
        assert!((marks[0]["audioStart"].as_f64().unwrap() - expected).abs() < 1e-9);
        assert_eq!(marks.as_array().unwrap().len(), 1);
        let mut short = request.clone();
        short["durations"] = json!([1.0, 2.0]);
        assert_eq!(piper_sentence_marks_json_v1(&short.to_string()), "[]");
    }
}
