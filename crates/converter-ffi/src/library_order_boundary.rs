//! The library's recent order and read dates for native clients.
use super::*;

/// Takes `{books:[{id, addedAt, lastOpenedAt?, lastPlayedAt?}]}` and returns
/// `{ids, lastReadAt}` from `converter_core::library_order::recent_order_json`, or null with a
/// stored error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_library_recent_order_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_library_recent_order_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::library_order::recent_order_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}
