//! The reader's projection of an EPUB file: chapters, their markup and the nested contents.
use super::*;

/// Reads the EPUB at `path` (a NUL-terminated UTF-8 file path) and returns the reader book JSON
/// of `converter_core::reader::inspect_epub_json`: `{bookTitle, bookAuthor, language, chapters,
/// toc}`. On failure (unreadable file, invalid or oversized book) returns null and stores the
/// error for `converter_last_error`. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `path` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_reader_book_json_v1(path: *const c_char) -> *mut c_char {
    ffi_guard(
        "converter_reader_book_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let path = match c_string(path, "path") {
                Ok(value) => value,
                Err(error) => return fail(error),
            };
            let bytes = match std::fs::read(&path) {
                Ok(bytes) => bytes,
                Err(error) => return fail(format!("cannot read {path}: {error}")),
            };
            match converter_core::reader::inspect_epub_json(&bytes) {
                Ok(json) => match CString::new(json) {
                    Ok(value) => value.into_raw(),
                    Err(error) => fail(format!("result contains NUL: {error}")),
                },
                Err(error) => fail(error.to_string()),
            }
        },
    )
}
