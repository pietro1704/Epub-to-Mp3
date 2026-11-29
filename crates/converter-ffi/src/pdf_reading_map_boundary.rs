//! Places PDF pages on the narration axis for clients.
use super::*;

/// Takes the JSON request of `converter_core::pdf_reading_map_json` and returns its response,
/// or null with a stored error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_pdf_reading_map_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_pdf_reading_map_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::pdf_reading_map_json(&request).map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}
