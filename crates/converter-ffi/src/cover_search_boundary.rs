use super::chapter_names_boundary::json_result;
use super::panic_boundary::ffi_guard;
use super::{c_string, clear_last_error, fail};
use converter_core::cover_search::cover_search_json;
use std::os::raw::c_char;

/// Plans, searches, ranks and loads replacement book covers from one JSON request
/// (`action`: `plan`, `search`, `rank` or `image`). `search` and `image` block on the
/// network, so call it off the UI thread. An unreachable source is reported in the
/// answer's `error`; a malformed request returns null and sets `converter_last_error`.
/// Free the result with `converter_string_free`.
#[no_mangle]
pub unsafe extern "C" fn converter_cover_search_json_v1(request: *const c_char) -> *mut c_char {
    ffi_guard(
        "converter_cover_search_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            match c_string(request, "request") {
                Ok(request) => json_result(cover_search_json(&request)),
                Err(error) => fail(error),
            }
        },
    )
}
