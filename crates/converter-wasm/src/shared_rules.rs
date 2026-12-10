//! Shared view rules, exported as converter-core defines them.
use converter_core::narration_pairing::NarrationPairing;
use wasm_bindgen::prelude::*;

fn js_error(error: serde_json::Error) -> JsValue {
    JsValue::from_str(&error.to_string())
}

/// `{state?,events:[..]}` in, `{entries,summary}` out.
#[wasm_bindgen]
pub fn conversion_queue_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::conversion_queue::conversion_queue_json(request_json).map_err(js_error)
}

#[wasm_bindgen]
pub fn pdf_reading_map_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::pdf_reading_map_json(request_json).map_err(js_error)
}

/// `{events:[..]}` in, `{chapters,summary}` out.
#[wasm_bindgen]
pub fn chapter_downloads_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::chapter_downloads::chapter_downloads_json(request_json).map_err(js_error)
}

/// `{books:[{id,addedAt,lastOpenedAt?,lastPlayedAt?}]}` in, `{ids}` out, most recent first.
#[wasm_bindgen]
pub fn library_recent_order_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::library_order::recent_order_json(request_json).map_err(js_error)
}

/// `{pausedAtMs?,nowMs,positionSeconds,shortRewindSeconds?,longRewindSeconds?,alreadyRewoundSeconds?}`
/// in, `{pause,rewindSeconds,positionSeconds}` out.
#[wasm_bindgen]
pub fn playback_resume_rewind_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::resume_rewind::resume_rewind_json(request_json).map_err(js_error)
}

/// The rewind choices, defaults and pause thresholds.
#[wasm_bindgen]
pub fn playback_resume_rewind_options_json_v1() -> String {
    converter_core::resume_rewind::resume_rewind_options_json()
}

/// `{chapters:[{index?,text?,chars?,textOffset?}]}` in, `{seconds,byIndex}` out.
#[wasm_bindgen]
pub fn chapter_duration_estimates_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::chapter_duration::chapter_duration_estimates_json(request_json)
        .map_err(js_error)
}

/// `{chapterIndex,text,textOffset?,durationSeconds?,wpm?,segments?}` in, `{source,spans,timing}` out.
#[wasm_bindgen]
pub fn sentence_timing_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::sentence_spans::sentence_timing_json(request_json).map_err(js_error)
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
