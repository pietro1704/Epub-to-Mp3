//! The bounded on-device log for native clients (card DEVICE-LOGS-BOUNDED-20261214).
//!
//! `converter_device_log_open_v1(dir, client)` once per launch with an app-private directory,
//! then `converter_device_log_append_v1(component, event, fields_json)` for each event,
//! `converter_device_log_flush_v1()` when the app goes to the background, and
//! `converter_device_log_path_v1()` for the current file. Size and file count are capped by
//! `converter_core::device_log`; the functions return 0 on success and -1 on failure (the
//! reason is stored for `converter_last_error`), and never panic across the boundary.
use super::*;
use converter_core::device_log::DeviceLog;
use std::sync::Mutex;

static LOG: Mutex<Option<DeviceLog>> = Mutex::new(None);

fn with_log(action: impl FnOnce(&mut DeviceLog) -> std::io::Result<()>) -> i32 {
    let mut guard = LOG.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    match guard.as_mut() {
        None => fail::<i32>("device log is not open".to_string()) - 1,
        Some(log) => match action(log) {
            Ok(()) => 0,
            Err(error) => fail::<i32>(error.to_string()) - 1,
        },
    }
}

/// Opens the log in `dir` for `client` (`ios`, `macos`, ...). Returns 0, or -1 on failure.
///
/// # Safety
/// Both pointers must be NUL-terminated strings.
#[no_mangle]
pub unsafe extern "C" fn converter_device_log_open_v1(
    dir: *const c_char,
    client: *const c_char,
) -> i32 {
    ffi_guard("converter_device_log_open_v1", -1, || {
        clear_last_error();
        let opened = unsafe { c_string(dir, "dir") }
            .and_then(|dir| unsafe { c_string(client, "client") }.map(|client| (dir, client)))
            .and_then(|(dir, client)| {
                DeviceLog::open(std::path::Path::new(&dir), &client).map_err(|e| e.to_string())
            });
        match opened {
            Ok(log) => {
                *LOG.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(log);
                0
            }
            Err(error) => fail::<i32>(error) - 1,
        }
    })
}

/// Appends one event; `fields_json` is a JSON value (null pointer means `{}`). Returns 0 or -1.
///
/// # Safety
/// Non-null pointers must be NUL-terminated strings.
#[no_mangle]
pub unsafe extern "C" fn converter_device_log_append_v1(
    component: *const c_char,
    event: *const c_char,
    fields_json: *const c_char,
) -> i32 {
    ffi_guard("converter_device_log_append_v1", -1, || {
        clear_last_error();
        let parsed = unsafe { c_string(component, "component") }
            .and_then(|c| unsafe { c_string(event, "event") }.map(|e| (c, e)))
            .and_then(|(c, e)| {
                let fields = if fields_json.is_null() {
                    Ok(serde_json::json!({}))
                } else {
                    unsafe { c_string(fields_json, "fields_json") }
                        .and_then(|raw| serde_json::from_str(&raw).map_err(|e| e.to_string()))
                };
                fields.map(|f| (c, e, f))
            });
        match parsed {
            Ok((component, event, fields)) => {
                with_log(|log| log.append(&component, &event, &fields))
            }
            Err(error) => fail::<i32>(error) - 1,
        }
    })
}

/// Flushes the log to disk. Returns 0 or -1.
#[no_mangle]
pub extern "C" fn converter_device_log_flush_v1() -> i32 {
    ffi_guard("converter_device_log_flush_v1", -1, || {
        clear_last_error();
        with_log(|log| log.flush())
    })
}

/// The current log file path, or null when the log is not open. Free with `converter_string_free`.
#[no_mangle]
pub extern "C" fn converter_device_log_path_v1() -> *mut c_char {
    ffi_guard("converter_device_log_path_v1", std::ptr::null_mut(), || {
        let guard = LOG.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        match guard
            .as_ref()
            .and_then(|log| CString::new(log.path().to_string_lossy().to_string()).ok())
        {
            Some(path) => path.into_raw(),
            None => std::ptr::null_mut(),
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    #[test]
    fn open_append_flush_and_path_write_one_json_line() {
        let dir = tempfile::tempdir().unwrap();
        let dir_c = CString::new(dir.path().to_str().unwrap()).unwrap();
        let client = CString::new("android").unwrap();
        let (component, event) = (
            CString::new("reader").unwrap(),
            CString::new("page_turn").unwrap(),
        );
        let fields = CString::new(r#"{"page":2}"#).unwrap();
        unsafe {
            assert_eq!(
                converter_device_log_open_v1(dir_c.as_ptr(), client.as_ptr()),
                0
            );
            assert_eq!(
                converter_device_log_append_v1(component.as_ptr(), event.as_ptr(), fields.as_ptr()),
                0
            );
            assert_eq!(
                converter_device_log_append_v1(
                    component.as_ptr(),
                    event.as_ptr(),
                    std::ptr::null()
                ),
                0
            );
            let bad = CString::new("{").unwrap();
            assert_eq!(
                converter_device_log_append_v1(component.as_ptr(), event.as_ptr(), bad.as_ptr()),
                -1
            );
            assert_eq!(converter_device_log_flush_v1(), 0);
            let path = converter_device_log_path_v1();
            let text = std::fs::read_to_string(CStr::from_ptr(path).to_str().unwrap()).unwrap();
            converter_string_free(path);
            assert_eq!(text.lines().count(), 2);
            assert!(text.contains("\"page\":2"));
        }
    }
}
