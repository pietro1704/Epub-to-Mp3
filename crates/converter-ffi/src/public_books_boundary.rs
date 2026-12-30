use super::chapter_names_boundary::json_result;
use super::panic_boundary::ffi_guard;
use super::{c_string, clear_last_error, fail};
use converter_core::public_books::public_books_json;
use std::os::raw::c_char;

/// Searches public-domain books from `{query, language, page, cacheDir}` and answers
/// `{state, books, hasMore}`. Blocks on the network, so call it off the UI thread.
/// A malformed request returns null and sets `converter_last_error`.
/// Free the result with `converter_string_free`.
#[no_mangle]
pub unsafe extern "C" fn converter_public_books_json_v1(request: *const c_char) -> *mut c_char {
    ffi_guard(
        "converter_public_books_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            match c_string(request, "request") {
                Ok(request) => json_result(public_books_json(&request)),
                Err(error) => fail(error),
            }
        },
    )
}
