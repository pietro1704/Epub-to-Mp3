//! The reader's sentences, their estimated timing and the follow-narration page turn.
use super::*;

/// Takes `{chapterIndex, text, narrationHtml?, textOffset?, durationSeconds?, wpm?, segments?}`
/// and returns `{source, spans, timing, sourceText?}` from the shared sentence timing, or null
/// with a stored error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_sentence_timing_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_sentence_timing_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::sentence_spans::sentence_timing_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}

/// Real seconds needed to hear `audio_seconds` at `speed`
/// (`converter_core::playback_clock::clock_seconds`); an unusable speed counts as normal speed.
#[no_mangle]
pub extern "C" fn converter_playback_clock_seconds_v1(audio_seconds: f64, speed: f64) -> f64 {
    converter_core::playback_clock::clock_seconds(audio_seconds, speed)
}

/// Where a newly converted chapter enters the live queue
/// (`converter_core::playback_queue::insert_position`). `queued` holds `len` book chapter
/// numbers in play order; a null `queued` or a negative `current` appends (`len`).
///
/// # Safety
/// `queued` is null or points to `len` readable `i32` values.
#[no_mangle]
pub unsafe extern "C" fn converter_playback_queue_insert_position_v1(
    queued: *const i32,
    len: usize,
    current: i32,
    arrived: i32,
) -> usize {
    let Ok(current) = usize::try_from(current) else {
        return len;
    };
    if queued.is_null() {
        return len;
    }
    // SAFETY: the caller guarantees `len` readable values behind the non-null pointer.
    let queued = unsafe { std::slice::from_raw_parts(queued, len) };
    converter_core::playback_queue::insert_position(queued, current, arrived)
}

/// The page the reader turns to while following the narration, or -1 to stay
/// (`converter_core::narration_pairing::follow_target`). A negative `narrated` means nothing is
/// narrated here; a negative `shown` is invalid and stays.
#[no_mangle]
pub extern "C" fn converter_follow_target_page_v1(
    suspended: bool,
    shown: i32,
    narrated: i32,
    follow: bool,
) -> i32 {
    let Ok(shown) = u32::try_from(shown) else {
        return -1;
    };
    let narrated = u32::try_from(narrated).ok();
    converter_core::narration_pairing::follow_target(suspended, shown, narrated, follow)
        .and_then(|page| i32::try_from(page).ok())
        .unwrap_or(-1)
}
