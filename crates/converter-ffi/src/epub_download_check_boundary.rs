//! Checks a downloaded EPUB against the strict acceptance policy.
use super::*;

/// Takes `{path}` and returns the JSON of `converter_core::epub_download_check::check_download_epub_json`
/// (`{ok, reason?}`), or null with a stored error.
/// Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_epub_download_check_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_epub_download_check_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|job| {
                converter_core::epub_download_check::check_download_epub_json(&job)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}
