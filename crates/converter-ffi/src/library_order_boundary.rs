//! The library's recent order, read dates and backup metadata for native clients.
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

/// Takes `{metadata: {..}, excludedFromBackup?: bool}` and returns
/// `{metadata: {..}, excludedFromBackup: bool}`, or null with a stored error.
/// The caller stores the returned metadata in the same library entry after a
/// successful write. Free the returned string with `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_library_book_backup_exclusion_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_library_book_backup_exclusion_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::library_backup::book_backup_exclusion_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}

/// Plans a library restore from a backup manifest.
///
/// Takes `{manifest, existingBookIds, existingSettingKeys}` and returns
/// `{books, skipped, positions, settings}`, or null with a stored error. Local
/// books, positions and settings win. Free the returned string with
/// `converter_string_free`.
///
/// # Safety
/// A non-null `request_json` must be a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn converter_library_restore_plan_json_v1(
    request_json: *const c_char,
) -> *mut c_char {
    ffi_guard(
        "converter_library_restore_plan_json_v1",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let result = unsafe { c_string(request_json, "request_json") }.and_then(|request| {
                converter_core::library_backup::plan_library_restore_json(&request)
                    .map_err(|error| error.to_string())
            });
            match result.and_then(|json| CString::new(json).map_err(|error| error.to_string())) {
                Ok(json) => json.into_raw(),
                Err(error) => fail(error),
            }
        },
    )
}
