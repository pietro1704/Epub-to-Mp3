//! How far playback steps back when a book resumes after a pause, for native clients.
use super::*;

/// Takes `{pausedAtMs?, nowMs, positionSeconds, microRewindSeconds?, shortRewindSeconds?,
/// longRewindSeconds?, bookMicroRewindSeconds?, bookShortRewindSeconds?, bookLongRewindSeconds?,
/// alreadyRewoundSeconds?, movedAfterPause?, savedPositionSeconds?}` and returns
/// `{pause, rewindSeconds, positionSeconds}` from
/// `converter_core::resume_rewind::resume_rewind_json`, or null with a stored error. Free the
/// result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_playback_resume_rewind_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_playback_resume_rewind_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::resume_rewind::resume_rewind_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}

/// The rewind choices, defaults and pause thresholds as
/// `{options, shortRewindSeconds, longRewindSeconds, shortPauseSeconds, longPauseSeconds,
/// microOptions, microRewindSeconds}`.
/// Free the result with `converter_string_free`.
#[no_mangle]
pub extern "C" fn converter_playback_resume_rewind_options_json_v1() -> *mut c_char {
    ffi_guard(
        "converter_playback_resume_rewind_options_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            match CString::new(converter_core::resume_rewind::resume_rewind_options_json()) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error.to_string()),
            }
        },
    )
}
