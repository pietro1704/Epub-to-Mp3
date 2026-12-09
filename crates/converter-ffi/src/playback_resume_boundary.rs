//! Where a rebuilt playback queue opens after a relaunch, for native clients.
use super::*;

/// Takes `{saved?:{chapterIndex, positionSeconds, textOffset?, estimated?}, readerChapterIndex?,
/// queue:[{chapterIndex, textOffset?}]}` and returns `{queueIndex, positionSeconds, exact}` or
/// `null` (the queue must not be loaded) from
/// `converter_core::playback_resume::restore_target_json`, or a null pointer with a stored
/// error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_playback_resume_restore_target_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_playback_resume_restore_target_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::playback_resume::restore_target_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}
