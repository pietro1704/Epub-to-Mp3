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

/// Returns `{"version":1,"sourceOffset":n,"sourceLength":m}` from the `len` bytes of a whole
/// ID3 tag at `tag` (a streamed playback chunk's leading tag), or null when it has no valid
/// anchor; no error is stored for that case. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `tag` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn converter_chunk_anchor_json_v1(tag: *const u8, len: usize) -> *mut c_char {
    ffi_guard(
        "converter_chunk_anchor_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            if tag.is_null() {
                return std::ptr::null_mut();
            }
            let tag = unsafe { std::slice::from_raw_parts(tag, len) };
            converter_core::chunk_anchor_json(tag)
                .and_then(|json| CString::new(json).ok())
                .map_or(std::ptr::null_mut(), CString::into_raw)
        },
    )
}

/// Returns the narration timeline of a finished chapter file from the `len` bytes of its whole
/// leading ID3 tag at `tag`: `{"version":1,"spans":[{"audioStart":s,"duration":d,
/// "sourceOffset":n,"sourceLength":m}]}`, or null when the tag says nothing about what its
/// audio speaks; no error is stored for that case. Free the result with
/// `converter_string_free`.
///
/// # Safety
/// A non-null `tag` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn converter_narration_timeline_json_v1(
    tag: *const u8,
    len: usize,
) -> *mut c_char {
    ffi_guard(
        "converter_narration_timeline_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            if tag.is_null() {
                return std::ptr::null_mut();
            }
            let tag = unsafe { std::slice::from_raw_parts(tag, len) };
            converter_core::narration_timeline_json(tag)
                .and_then(|json| CString::new(json).ok())
                .map_or(std::ptr::null_mut(), CString::into_raw)
        },
    )
}

#[cfg(test)]
mod chunk_anchor_tests {
    use super::*;

    #[test]
    fn reads_the_anchor_of_a_tag_and_rejects_anything_else() {
        let payload = [
            b"epubtomp3.chunk-anchor\0".as_slice(),
            br#"{"version":1,"sourceOffset":3,"sourceLength":9}"#,
        ]
        .concat();
        let mut tag = b"ID3\x03\0\0\0\0\0".to_vec();
        tag.push((payload.len() + 10) as u8);
        tag.extend(b"PRIV");
        tag.extend((payload.len() as u32).to_be_bytes());
        tag.extend([0, 0]);
        tag.extend(payload);
        unsafe {
            let result = converter_chunk_anchor_json_v1(tag.as_ptr(), tag.len());
            assert_eq!(
                std::ffi::CStr::from_ptr(result).to_str().unwrap(),
                r#"{"version":1,"sourceOffset":3,"sourceLength":9}"#
            );
            crate::converter_string_free(result);
            assert!(converter_chunk_anchor_json_v1(std::ptr::null(), 0).is_null());
            assert!(converter_chunk_anchor_json_v1(tag.as_ptr(), 12).is_null());
        }
    }

    fn tag(owner: &[u8], json: &[u8]) -> Vec<u8> {
        let payload = [owner, json].concat();
        let size = payload.len() + 10;
        let mut tag = b"ID3\x03\0\0\0\0".to_vec();
        tag.extend([(size >> 7) as u8, (size & 0x7f) as u8]);
        tag.extend(b"PRIV");
        tag.extend((payload.len() as u32).to_be_bytes());
        tag.extend([0, 0]);
        tag.extend(payload);
        tag
    }

    #[test]
    fn reads_the_timeline_of_a_chapter_file_and_of_a_single_segment() {
        let spans = br#"{"version":1,"spans":[{"audioStart":0.0,"duration":2.5,"sourceOffset":3,"sourceLength":9}]}"#;
        let file = tag(b"epubtomp3.narration-timeline\0", spans);
        let segment = tag(
            b"epubtomp3.chunk-anchor\0",
            br#"{"version":1,"sourceOffset":3,"sourceLength":9}"#,
        );
        unsafe {
            let read = |tag: &[u8]| {
                let result = converter_narration_timeline_json_v1(tag.as_ptr(), tag.len());
                let json = std::ffi::CStr::from_ptr(result)
                    .to_str()
                    .unwrap()
                    .to_owned();
                crate::converter_string_free(result);
                json
            };
            assert_eq!(read(&file).as_bytes(), spans);
            // One segment is the whole file: its anchor speaks from the first second to the end.
            assert_eq!(
                read(&segment),
                r#"{"version":1,"spans":[{"audioStart":0.0,"sourceOffset":3,"sourceLength":9}]}"#
            );
            assert!(converter_narration_timeline_json_v1(std::ptr::null(), 0).is_null());
            assert!(converter_narration_timeline_json_v1(file.as_ptr(), 12).is_null());
        }
    }
}
