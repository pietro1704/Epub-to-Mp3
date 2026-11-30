//! Sentence marks for the browser's Piper voice, with the native engine's rules.
use wasm_bindgen::prelude::*;

/// Marks as `[{"sourceOffset":n,"audioStart":s}]`: scalar offsets in `text`, seconds in the
/// encoded MP3. Anything that cannot be matched safely gives `[]`.
#[wasm_bindgen]
pub fn piper_sentence_marks_json_v1(_request: &str) -> String {
    "[]".into()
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
            "text": "A. B.", "phonemes": ["a", ".", "b", "."], "phonemeIds": ids,
            "phonemeIdMap": {"^": [1], "_": [0], "$": [2], "a": [10], ".": [11], "b": [12]},
            "durations": vec![2.0; ids.len()], "samples": 2 * ids.len() * 256, "sampleRate": 22_050,
        });
        let marks: Value =
            serde_json::from_str(&piper_sentence_marks_json_v1(&request.to_string())).unwrap();
        assert_eq!(marks[0]["sourceOffset"], 3);
        let expected = (2 * 9 * 256) as f64 / 22_050.0 + 1057.0 / 24_000.0;
        assert!((marks[0]["audioStart"].as_f64().unwrap() - expected).abs() < 1e-9);
        assert_eq!(marks.as_array().unwrap().len(), 1);
        let mut short = request.clone();
        short["durations"] = json!([1.0, 2.0]);
        assert_eq!(piper_sentence_marks_json_v1(&short.to_string()), "[]");
    }
}
