//! Stable C ABI for opening and converting embedded EPUB sessions.
//!
//! Ownership contract:
//! - `converter_session_open` returns an owned opaque handle, or null on error.
//! - `converter_session_metadata_json` returns an owned UTF-8 string, or null on error.
//! - `converter_session_structure_json` returns the chapter list without text, owned, or null.
//! - `converter_session_free` and `converter_string_free` accept null and are no-ops.
//! - `converter_last_error` returns an owned UTF-8 error string, or null when no error exists.
//! - Every returned string must be released with `converter_string_free`.

#[cfg(feature = "piper-runtime")]
extern crate piper_runtime;

use converter_core::piper;
use converter_core::{
    config::AppConfig,
    conversion_control::ConversionControl,
    embedded::{EmbeddedBookMetadata, EmbeddedConversionSession},
    paths::resolve_paths_from,
};

use serde::Deserialize;
use serde_json::json;
use std::{
    collections::HashMap,
    ffi::{c_char, c_void, CStr, CString},
    path::Path,
    ptr,
    sync::Arc,
};

/// Opaque session handle owned by the caller.
#[repr(C)]
pub struct ConverterSession {
    session: EmbeddedConversionSession,
    platform_tts: Option<Arc<dyn converter_core::platform_tts::PlatformTts>>,
}

/// The cancellation context is borrowed only for one synchronous speech call.
pub type ConverterPlatformCancelled = unsafe extern "C" fn(*const c_void) -> bool;
pub type ConverterPlatformTtsCallback = Option<
    unsafe extern "C" fn(
        *const c_char,
        *const c_char,
        *const c_char,
        ConverterPlatformCancelled,
        *const c_void,
        *mut c_char,
        u32,
        *mut c_void,
    ) -> bool,
>;

/// A thread-safe conversion control owned independently of the book session.
/// Conversion clones the shared state before starting its worker. The caller
/// must synchronize handle operations with free; the worker never keeps this pointer.
#[repr(C)]
pub struct ConverterJobControl {
    control: ConversionControl,
    audio_chunks: Arc<std::sync::Mutex<AudioChunkQueue>>,
    /// Signalled when the consumer frees queue room; the producer blocks on it.
    audio_space: Arc<std::sync::Condvar>,
}

#[derive(Default)]
struct AudioChunkQueue {
    enabled: bool,
    events: std::collections::VecDeque<serde_json::Value>,
    error: Option<String>,
}
const AUDIO_CHUNK_QUEUE_CAPACITY: usize = 64;

/// Receives a UTF-8 JSON chapter event. The string is borrowed only for the
/// duration of the callback and must be copied by the caller.
pub type ConverterChapterCompletedCallback =
    Option<unsafe extern "C" fn(event_json: *const c_char, context: *mut c_void)>;
pub type ConverterProgressCallback =
    Option<unsafe extern "C" fn(event_json: *const c_char, context: *mut c_void)>;
/// Borrowed audio bytes are valid only for the callback duration. Returning
/// false cancels remaining synthesis before the chapter artifact is published.
pub type ConverterAudioChunkCallback = Option<
    unsafe extern "C" fn(
        source_chapter_index: usize,
        chunk_index: usize,
        audio: *const u8,
        audio_len: usize,
        context: *mut c_void,
    ) -> bool,
>;

#[repr(C)]
pub struct PiperStatus {
    pub runtime_loaded: bool,
    pub model_available: bool,
    pub abi_compatible: bool,
    pub engine_ready: bool,
}

pub type PiperRuntimeStatusC = PiperStatus;

thread_local! {
    static LAST_ERROR: std::cell::RefCell<Option<String>> = const { std::cell::RefCell::new(None) };
}

fn clear_last_error() {
    LAST_ERROR.with(|error| error.borrow_mut().take());
}

/// Records a conversion failure with the additive `[[error_code_v1]]` marker,
/// leaving the human message unchanged (see `WorkerError::code`).
fn fail_worker<T: Default>(error: &converter_core::worker::WorkerError) -> T {
    fail(error.message_with_code())
}

fn fail<T: Default>(error: String) -> T {
    LAST_ERROR.with(|slot| *slot.borrow_mut() = Some(error));
    // Null pointers, false/zero status and unit are the ABI failure sentinels.
    T::default()
}

mod panic_boundary;
use panic_boundary::ffi_guard;

unsafe fn c_string(value: *const c_char, name: &str) -> Result<String, String> {
    if value.is_null() {
        return Err(format!("invalid null {name}"));
    }
    CStr::from_ptr(value)
        .to_str()
        .map(str::to_owned)
        .map_err(|_| format!("{name} must be valid UTF-8"))
}

/// One chapter of the metadata payload. `footnotes` is additive: the key is
/// omitted when a chapter has none, so existing consumers see unchanged JSON (`anchors` likewise).
fn chapter_metadata_json(
    chapter: &converter_core::embedded::EmbeddedChapterMetadata,
) -> serde_json::Value {
    let mut value = json!({
        "index": chapter.index,
        "name": chapter.name,
        "sourcePath": chapter.source_path,
        "textChars": chapter.text_chars,
        "text": chapter.text,
        "level": chapter.level,
    });
    if !chapter.footnotes.is_empty() {
        value["footnotes"] = chapter
            .footnotes
            .iter()
            .map(|note| json!({ "number": note.number, "text": note.text }))
            .collect();
    }
    if !chapter.note_links.is_empty() {
        value["noteLinks"] = chapter.note_links.clone().into();
    }
    if !chapter.anchors.is_empty() {
        value["anchors"] = chapter
            .anchors
            .iter()
            .map(|(id, offset)| (id.clone(), json!(offset)))
            .collect::<serde_json::Map<_, _>>()
            .into();
    }
    value
}

fn toc_entry_json(entry: &converter_core::embedded::EmbeddedTocEntry) -> serde_json::Value {
    let mut value = json!({
        "title": entry.title,
        "level": entry.level,
        "chapterIndex": entry.chapter_index,
        "children": entry.children.iter().map(toc_entry_json).collect::<Vec<_>>(),
    });
    // Additive: only an entry that points inside its file carries a fragment.
    if let Some(fragment) = &entry.fragment {
        value["fragment"] = fragment.clone().into();
    }
    value
}

fn metadata_json(
    metadata: &EmbeddedBookMetadata,
    structure: &converter_core::structure::StructureVerification,
) -> String {
    let mut value = json!({
        "title": metadata.title,
        "author": metadata.author,
        "language": metadata.language,
        "chapters": metadata.chapters.iter().map(chapter_metadata_json).collect::<Vec<_>>(),
        "structure": {
            "source": format!("{:?}", structure.source),
            "verified": structure.verified,
            "requiresConfirmation": structure.requires_confirmation(),
            "mappedTocItems": structure.mapped_toc_items,
            "totalTocItems": structure.total_toc_items,
            "warnings": structure.warnings.iter().map(|warning| json!({
                "code": warning.code,
                "message": warning.message,
            })).collect::<Vec<_>>(),
        },
    });
    if !structure.notes.is_empty() {
        value["structure"]["notes"] = structure
            .notes
            .iter()
            .map(|note| {
                json!({
                    "code": note.code,
                    "message": note.message,
                })
            })
            .collect();
    }
    // Additive: a book without a contents list keeps the previous shape.
    if !metadata.toc.is_empty() {
        value["toc"] = metadata.toc.iter().map(toc_entry_json).collect();
    }
    // Additive: only a book with pages left out of narration reports the count.
    if metadata.skipped_pages > 0 {
        value["skipped_pages"] = metadata.skipped_pages.into();
    }
    value.to_string()
}

mod platform_speech_boundary;
pub use platform_speech_boundary::*;
#[cfg(test)]
use platform_speech_boundary::{platform_cancelled, PlatformCancellation};
mod conversion_options_boundary;
use conversion_options_boundary::EmbeddedConversionOptionsV1;
pub use conversion_options_boundary::*;
mod job_control_boundary;
pub use job_control_boundary::*;
mod chapter_audio_state_boundary;
mod chapter_downloads_boundary;
mod chapter_duration_boundary;
mod chapter_range_boundary;
mod conversion_chapter_progress_boundary;
mod conversion_queue_boundary;
mod device_log_boundary;
mod epub_download_check_boundary;
mod library_order_boundary;
mod library_progress_boundary;
mod playback_resume_boundary;
mod reading_position_boundary;
mod resume_rewind_boundary;
mod running_progress_boundary;
mod sentence_spans_boundary;
pub use chapter_audio_state_boundary::*;
pub use chapter_downloads_boundary::*;
pub use chapter_duration_boundary::*;
pub use chapter_range_boundary::*;
pub use conversion_chapter_progress_boundary::*;
pub use conversion_queue_boundary::*;
pub use library_order_boundary::*;
pub use library_progress_boundary::*;
pub use playback_resume_boundary::*;
pub use reading_position_boundary::*;
pub use resume_rewind_boundary::*;
pub use sentence_spans_boundary::*;
mod pdf_reading_map_boundary;
pub use pdf_reading_map_boundary::*;
mod book_metadata_boundary;
mod speech_alignment_boundary;
pub use speech_alignment_boundary::*;
mod chapter_names_boundary;
mod reader_book_boundary;
pub use reader_book_boundary::*;
mod reader_scroll_boundary;
pub use reader_scroll_boundary::*;
mod export_boundary;
pub use chapter_names_boundary::*;
mod cover_search_boundary;
mod public_books_boundary;
pub use cover_search_boundary::*;
pub use export_boundary::*;
pub use public_books_boundary::*;
mod session_boundary;
pub use book_metadata_boundary::*;
pub use session_boundary::*;
mod conversion_callback_boundary;
pub use conversion_callback_boundary::*;
mod conversion_job_execution;
use conversion_job_execution::convert_job_json;
#[cfg(test)]
use conversion_job_execution::{embedded_chapter_parallelism_cap, progress_log_line};
mod ffi_memory_boundary;
pub use ffi_memory_boundary::*;
mod model_catalog_boundary;
pub use model_catalog_boundary::*;
mod background_pacing_boundary;
pub use background_pacing_boundary::*;
mod language_model_boundary;
pub use language_model_boundary::*;
mod model_installation_boundary;
pub use model_installation_boundary::*;
mod model_install_operation_boundary;
pub use model_install_operation_boundary::*;
mod audio_artifact_boundary;
mod piper_runtime_boundary;
mod voice_audition_boundary;
pub use audio_artifact_boundary::converter_audio_prepare_v1;
pub use piper_runtime_boundary::*;
pub use voice_audition_boundary::converter_voice_audition_v1;
mod job_snapshot_boundary;
pub use job_snapshot_boundary::*;

#[cfg(any(
    all(target_os = "android", feature = "android-jni"),
    all(test, feature = "android-jni")
))]
mod android_jni;

#[cfg(test)]
#[path = "ffi_contract_tests.rs"]
mod tests;
