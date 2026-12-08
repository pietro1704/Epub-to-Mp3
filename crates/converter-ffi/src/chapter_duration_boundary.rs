//! Pre-synthesis chapter duration estimates for native clients.
use super::*;

/// Takes `{chapters:[{index?, text?, chars?, textOffset?}]}` and returns
/// `{seconds, byIndex}` from `converter_core::chapter_duration::chapter_duration_estimates_json`,
/// or null with a stored error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_chapter_duration_estimates_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_chapter_duration_estimates_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::chapter_duration::chapter_duration_estimates_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}
