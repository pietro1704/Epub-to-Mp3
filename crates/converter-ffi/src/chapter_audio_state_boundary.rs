//! Reads the per-chapter audio state of a conversion record for clients.
use super::*;

/// Takes the JSON of a persisted conversion record and returns the JSON of
/// `converter_core::chapter_audio_state::chapter_audio_state_json`, or null with a stored error.
/// Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `job_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_chapter_audio_state_json_v1(
    job_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_chapter_audio_state_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(job_json, "job_json") }.and_then(|job| {
                converter_core::chapter_audio_state::chapter_audio_state_json(&job)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}

/// `converter_core::chapter_audio_state::chapter_download_state_json`, or null with a stored error.
/// Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_chapter_download_state_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_chapter_download_state_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::chapter_audio_state::chapter_download_state_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}
