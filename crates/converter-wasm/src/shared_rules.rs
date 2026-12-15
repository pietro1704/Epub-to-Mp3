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

/// `{status,chapters:[{index,title}],events:[{kind,index,audioPath?}]}` in, live chapter progress out.
#[wasm_bindgen]
pub fn conversion_chapter_progress_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::conversion_chapter_progress::conversion_chapter_progress_json(request_json)
        .map_err(js_error)
}

/// `{savedChapterIndex, chapterCount}` in, `{chapterIndex, exact}` or `null` out.
#[wasm_bindgen]
pub fn reading_position_restore_target_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::reading_position::restore_target_json(request_json).map_err(js_error)
}

/// `{restoreResolved, candidate:{chapterIndex}, chapterCount?}` in, `{write, reason}` out.
#[wasm_bindgen]
pub fn reading_position_decide_save_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::reading_position::decide_save_json(request_json).map_err(js_error)
}

/// `{position: {..}|null, defaultSpeed}` in, `{speed, source: "book"|"default"}` out.
#[wasm_bindgen]
pub fn playback_speed_read_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::reading_position_speed::read_json(request_json).map_err(js_error)
}

/// `{position: {..}|null, speed: number|null}` in, `{position}` with the book's speed out.
#[wasm_bindgen]
pub fn playback_speed_write_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::reading_position_speed::write_json(request_json).map_err(js_error)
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

/// `{chapters:[{index?,name?,level?}],text?,from?,to?,all?}` in, `{all,start,end,text,error,options}` out.
#[wasm_bindgen]
pub fn chapter_range_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::chapter_range::chapter_range_json(request_json).map_err(js_error)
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chapter_range_json_v1_uses_book_numbering() {
        let request = serde_json::json!({
            "chapters": [
                {"index": "1", "name": "Intro", "level": 0},
                {"index": "2.1", "name": "Frutas", "level": 1}
            ],
            "from": 0,
            "to": 0
        })
        .to_string();
        let reply: serde_json::Value =
            serde_json::from_str(&chapter_range_json_v1(&request).expect("formatted"))
                .expect("json");
        assert_eq!(reply["text"], "1");
        assert_eq!(reply["start"], 0);
        assert_eq!(reply["end"], 0);
        assert_eq!(reply["options"][0]["label"], "1 Intro");
    }
}

/// `{enabled, readerOpen, foreground}` in, `{hold}` out: whether the screen must stay awake
/// (KEEP-SCREEN-ON-SETTING-20261214).
#[wasm_bindgen]
pub fn keep_screen_on_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::keep_screen_on::should_hold_json(request_json).map_err(js_error)
}

/// `{defaultEnabled}`: the "Keep screen on" setting before the user chose (off).
#[wasm_bindgen]
pub fn keep_screen_on_options_json_v1() -> String {
    converter_core::keep_screen_on::options_json()
}

/// `{saved, override, useSecondary?}` in, `{keepSecondary, carryPolicyVersion, allowOnlineFallback}` out.
#[wasm_bindgen]
pub fn tts_override_decision_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::tts_preferences::override_decision_json(request_json).map_err(js_error)
}
