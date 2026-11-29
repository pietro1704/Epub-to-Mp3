//! Reads the word timing that converter-core embeds in its MP3s.
use super::*;

/// Returns the validated passages (a JSON array) of the `len` bytes of a whole ID3 tag at
/// `tag`, or null when the tag carries no valid timing; no error is stored for that case.
/// Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `tag` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn converter_speech_alignment_json_v1(
    tag: *const u8,
    len: usize,
) -> *mut c_char {
    ffi_guard(
        "converter_speech_alignment_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            if tag.is_null() {
                return std::ptr::null_mut();
            }
            let tag = unsafe { std::slice::from_raw_parts(tag, len) };
            // serde_json escapes control characters, so the JSON never holds a NUL.
            converter_core::speech_alignment_json(tag)
                .and_then(|json| CString::new(json).ok())
                .map_or(std::ptr::null_mut(), CString::into_raw)
        },
    )
}
