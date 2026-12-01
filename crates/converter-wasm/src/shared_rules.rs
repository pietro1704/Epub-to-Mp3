//! Shared view rules, exported as converter-core defines them.
use converter_core::chapter_downloads::{ChapterDownloadEvent, ChapterDownloads};
use converter_core::narration_pairing::NarrationPairing;
use serde_json::json;
use wasm_bindgen::prelude::*;

fn js_error(error: serde_json::Error) -> JsValue {
    JsValue::from_str(&error.to_string())
}

#[wasm_bindgen]
pub fn pdf_reading_map_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::pdf_reading_map_json(request_json).map_err(js_error)
}

/// Applies `[event,..]` in order and returns `{chapters,summary}`.
#[wasm_bindgen]
pub fn chapter_downloads_json_v1(events_json: &str) -> Result<String, JsValue> {
    let events: Vec<ChapterDownloadEvent> = serde_json::from_str(events_json).map_err(js_error)?;
    let mut board = ChapterDownloads::default();
    for event in events {
        board.apply(event);
    }
    Ok(json!({"chapters": board.chapters, "summary": board.summary()}).to_string())
}

#[wasm_bindgen]
pub fn playback_clock_seconds_v1(audio_seconds: f64, speed: f64) -> f64 {
    converter_core::playback_clock::clock_seconds(audio_seconds, speed)
}

#[wasm_bindgen]
#[derive(Default)]
pub struct FollowPairing(NarrationPairing);

#[wasm_bindgen]
impl FollowPairing {
    #[wasm_bindgen(constructor)]
    pub fn new() -> Self {
        Self::default()
    }

    pub fn suspend_after_manual_turn(&mut self) {
        self.0.suspend_after_manual_turn();
    }

    pub fn resume(&mut self) {
        self.0.resume();
    }

    pub fn target_page(&mut self, shown: u32, narrated: Option<u32>, follow: bool) -> Option<u32> {
        self.0.target_page(shown, narrated, follow)
    }
}
