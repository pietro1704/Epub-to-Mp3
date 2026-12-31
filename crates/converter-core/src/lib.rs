//! Domain types for the conversion pipeline.

/// `eprintln!` panics when stderr fails; diagnostics are best effort.
macro_rules! diagnostic {
    ($($arg:tt)*) => {{
        use std::io::Write as _;
        let _ = writeln!(std::io::stderr(), $($arg)*);
    }};
}
pub(crate) use diagnostic;

#[cfg(not(target_arch = "wasm32"))]
pub mod book_input;
#[cfg(not(target_arch = "wasm32"))]
pub mod book_source;

#[cfg(not(target_arch = "wasm32"))]
pub mod adaptive;
#[cfg(not(target_arch = "wasm32"))]
pub mod audio;
#[cfg(not(target_arch = "wasm32"))]
pub mod cache;
pub mod chapter_audio_state;
pub mod chapter_downloads;
pub mod chapter_duration;
pub mod chapter_names;
pub mod chapter_range;
#[cfg(not(target_arch = "wasm32"))]
pub mod config;
pub mod conversion_chapter_progress;
#[cfg(not(target_arch = "wasm32"))]
pub mod conversion_control;
#[cfg(not(target_arch = "wasm32"))]
pub mod conversion_liveness;
pub mod conversion_queue;
#[cfg(not(target_arch = "wasm32"))]
pub mod conversion_selection;
#[cfg(not(target_arch = "wasm32"))]
pub mod cover_search;
#[cfg(not(target_arch = "wasm32"))]
pub mod desktop_tts;
pub mod device_language_models;
#[cfg(not(target_arch = "wasm32"))]
pub mod embedded;
pub mod epub;
pub mod epub_download_check;
pub mod ingestion;
#[cfg(not(target_arch = "wasm32"))]
pub mod jobs;
pub mod language;
pub mod language_model_resolution;
pub mod library_backup;
pub mod library_order;
pub mod library_progress;
pub mod model_catalog;
#[cfg(not(target_arch = "wasm32"))]
pub mod model_store;
pub mod narration_pairing;
pub mod narration_plan;
pub mod now_playing_leaf;
pub mod ocr_pages;
mod parallel_columns;
#[cfg(not(target_arch = "wasm32"))]
pub mod paths;
pub mod pcm;
mod pdf_reading_map;
#[cfg(not(target_arch = "wasm32"))]
pub mod public_books;
pub mod running_progress;
pub use pdf_reading_map::pdf_reading_map_json;
pub mod device_log;
pub mod keep_screen_on;
#[cfg(not(target_arch = "wasm32"))]
pub mod piper;
#[cfg(not(target_arch = "wasm32"))]
pub mod platform_tts;
pub mod play_tap;
pub mod playback_auto_start;
pub mod playback_clock;
pub mod playback_queue;
pub mod playback_resume;
pub mod playing_book;
pub mod pronunciation;
pub mod punctuation_narration;
pub mod reader;
pub mod reading_position;
pub mod reading_position_speed;
pub mod resume_rewind;
pub mod sentence_spans;
mod speech_alignment;
pub use speech_alignment::{chunk_anchor_json, narration_timeline_json, speech_alignment_json};
pub mod speech_model_library;
mod speech_silence;
pub mod structure;
pub mod synthesis_performance;
pub mod text;
pub mod toc;
#[cfg(not(target_arch = "wasm32"))]
pub mod tts;
pub mod tts_preferences;
pub mod tts_session;
#[cfg(not(target_arch = "wasm32"))]
pub mod worker;
mod zip_names;

// Exercise the production Piper decoder in the model-free workspace test gate.
#[cfg(test)]
#[allow(dead_code)]
#[path = "../../../native/vendor/piper-rs/src/model_config.rs"]
mod piper_model_config_contract;
