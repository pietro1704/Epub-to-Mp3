//! The saved reading position rules, for native clients.
use super::*;

fn json_call(
    name: &'static str,
    request_json: *const c_char,
    run: fn(&str) -> Result<String, serde_json::Error>,
) -> *mut c_char {
    ffi_guard(name, std::ptr::null_mut(), || {
        clear_last_error();
        let result = unsafe { c_string(request_json, "request_json") }
            .and_then(|request| run(&request).map_err(|error| error.to_string()));
        match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
            Ok(json) => json.into_raw(),
            Err(error) => fail(error),
        }
    })
}

/// Takes `{restoreResolved, candidate:{chapterIndex}, chapterCount?}` and returns
/// `{write, reason}` from `converter_core::reading_position::decide_save_json`, or null with a
/// stored error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_reading_position_decide_save_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    json_call(
        "converter_reading_position_decide_save_json_v1",
        request_json,
        converter_core::reading_position::decide_save_json,
    )
}

/// Takes `{savedChapterIndex, chapterCount}` and returns `{chapterIndex, exact}` or `null`
/// from `converter_core::reading_position::restore_target_json`, or null pointer with a stored
/// error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_reading_position_restore_target_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    json_call(
        "converter_reading_position_restore_target_json_v1",
        request_json,
        converter_core::reading_position::restore_target_json,
    )
}

/// Takes `{savedChapterIndex?, currentChapterIndex?, chapterChars}` and returns
/// `{chapterIndex, exact}` or `null` from `converter_core::reading_position::opening_target_json`,
/// or null pointer with a stored error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_reading_position_opening_target_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    json_call(
        "converter_reading_position_opening_target_json_v1",
        request_json,
        converter_core::reading_position::opening_target_json,
    )
}

/// Takes `{position: {..}|null, defaultSpeed}` and returns `{speed, source}` from
/// `converter_core::reading_position_speed::read_json`, or null with a stored error.
/// Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_playback_speed_read_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    json_call(
        "converter_playback_speed_read_json_v1",
        request_json,
        converter_core::reading_position_speed::read_json,
    )
}

/// Takes `{position: {..}|null, speed: number|null}` and returns `{position}` with the book's own
/// speed set (or removed on null), or null with a stored error for a speed outside 0.5..=4.0.
/// Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_playback_speed_write_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    json_call(
        "converter_playback_speed_write_json_v1",
        request_json,
        converter_core::reading_position_speed::write_json,
    )
}
