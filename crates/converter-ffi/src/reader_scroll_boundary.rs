//! Continuous-scroll reading-position model for native readers (JSON in, JSON out).
use super::*;

/// Runs one continuous-scroll operation. `request` is the NUL-terminated JSON documented in
/// `converter_core::reader::continuous`; the result is the matching JSON reply. On failure,
/// returns null and stores the error for `converter_last_error`. Free the result with
/// `converter_string_free`.
#[no_mangle]
pub unsafe extern "C" fn converter_reader_scroll_plan_json_v1(
    request: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_reader_scroll_plan_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let request = match c_string(request, "request") {
                Ok(value) => value,
                Err(error) => return fail(error),
            };
            match converter_core::reader::continuous::scroll_plan_json(&request) {
                Ok(json) => match CString::new(json) {
                    Ok(value) => value.into_raw(),
                    Err(error) => fail(format!("result contains NUL: {error}")),
                },
                Err(error) => fail(error),
            }
        },
    )
}
