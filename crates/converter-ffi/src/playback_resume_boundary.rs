//! Where a rebuilt playback queue opens after a relaunch, for native clients.
use super::*;

/// Takes `{saved?:{chapterIndex, positionSeconds, textOffset?, estimated?}, readerChapterIndex?,
/// queue:[{chapterIndex, textOffset?}]}` and returns `{queueIndex, positionSeconds, exact}` or
/// `null` (the queue must not be loaded) from
/// `converter_core::playback_resume::restore_target_json`, or a null pointer with a stored
/// error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_playback_resume_restore_target_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_playback_resume_restore_target_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::playback_resume::restore_target_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}

/// Takes the `AutoStartRequest` JSON of `converter_core::playback_auto_start` and returns
/// `{action: "start"|"wait"|"skip", reason}`: whether a reopened book starts by itself
/// (AUTO-RESUME-PLAYBACK-ON-OPEN-20261209), or a null pointer with a stored error. Free the result
/// with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_playback_auto_start_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_playback_auto_start_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::playback_auto_start::decide_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}

/// `{defaultEnabled}`: the "Resume playback when the app opens" setting before the user chose.
/// Free the result with `converter_string_free`.
#[no_mangle]
pub extern "C" fn converter_playback_auto_start_options_json_v1() -> *mut c_char {
    ffi_guard(
        "converter_playback_auto_start_options_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            match CString::new(converter_core::playback_auto_start::options_json()) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error.to_string()),
            }
        },
    )
}

/// Takes `{playingBookId, bookId}` and returns `{isPlaying}`: whether `bookId` is the book the
/// player holds (PLAYING-BOOK-IDENTITY-IN-CORE-20261214), or a null pointer with a stored error.
/// Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_playing_book_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_playing_book_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::playing_book::is_playing_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}

/// Takes the facts of a Play tap (see `converter_core::play_tap::PlayTapRequest`) and returns
/// `{decision}`: `pause`, `resume`, `startFromReaderPage` or `offerStartChoice` (SHARED-B14), or a
/// null pointer with a stored error. Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_play_tap_json_v1(request_json: *const c_char) -> *mut c_char {
    ffi_guard("converter_play_tap_json_v1", std::ptr::null_mut(), || {
        clear_last_error();
        let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
            converter_core::play_tap::decide_json(&request).map_err(|error| error.to_string())
        });
        match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
            Ok(json) => json.into_raw(),
            Err(error) => fail(error),
        }
    })
}

/// `{defaultEnabled}`: the "Keep screen on" reader setting before the user chose (off). Free the
/// result with `converter_string_free`.
#[no_mangle]
pub extern "C" fn converter_keep_screen_on_options_json_v1() -> *mut c_char {
    ffi_guard(
        "converter_keep_screen_on_options_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            match CString::new(converter_core::keep_screen_on::options_json()) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error.to_string()),
            }
        },
    )
}

/// Takes `{enabled, readerOpen, foreground}` and returns `{hold}`: whether the client must hold
/// the screen awake (KEEP-SCREEN-ON-SETTING-20261214), or a null pointer with a stored error.
/// Free the result with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_keep_screen_on_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_keep_screen_on_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::keep_screen_on::should_hold_json(&request)
                    .map_err(|e| e.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|e| e.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}

/// Takes `{toc:[{title, chapterIndex?, fragment?, children}], anchors:{"<chapter>":{"<id>":offset}},
/// chapterIndex, chapterTextLength, textOffset?, positionSeconds, durationSeconds}` and returns
/// `{title, number, startSeconds, endSeconds, durationSeconds, elapsedSeconds}` for the smallest
/// contents entry being narrated, or `null` when the book has no contents list
/// (NOW-PLAYING-LEAF-CHAPTER-20261214), or a null pointer with a stored error. Free the result
/// with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_now_playing_leaf_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_now_playing_leaf_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::now_playing_leaf::narrated_leaf_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}
