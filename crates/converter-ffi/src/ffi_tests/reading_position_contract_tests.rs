#[test]
fn reading_position_json_refuses_a_default_position_before_the_restore() {
    let request =
        CString::new(r#"{"restoreResolved":false,"candidate":{"chapterIndex":0}}"#).unwrap();
    unsafe {
        let raw = converter_reading_position_decide_save_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(
            reply,
            serde_json::json!({"write": false, "reason": "restore-pending"})
        );

        let bad = CString::new(r#"{"candidate":{"chapterIndex":0}}"#).unwrap();
        assert!(converter_reading_position_decide_save_json_v1(bad.as_ptr()).is_null());
        assert!(converter_reading_position_decide_save_json_v1(ptr::null()).is_null());

        let restore = CString::new(r#"{"savedChapterIndex":30,"chapterCount":20}"#).unwrap();
        let raw = converter_reading_position_restore_target_json_v1(restore.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(
            reply,
            serde_json::json!({"chapterIndex": 19, "exact": false})
        );
    }
}

#[test]
fn playback_speed_json_reads_and_writes_the_books_own_speed() {
    let call = |function: unsafe extern "C" fn(*const c_char) -> *mut c_char, json: &str| {
        let request = CString::new(json).unwrap();
        unsafe {
            let raw = function(request.as_ptr());
            if raw.is_null() {
                return None;
            }
            let reply: serde_json::Value =
                serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
            converter_string_free(raw);
            Some(reply)
        }
    };
    assert_eq!(
        call(
            converter_playback_speed_write_json_v1,
            r#"{"position":{"chapter":1},"speed":1.5}"#
        ),
        Some(serde_json::json!({"position": {"chapter": 1, "playbackSpeed": 1.5}}))
    );
    assert_eq!(
        call(
            converter_playback_speed_read_json_v1,
            r#"{"position":{"playbackSpeed":1.5},"defaultSpeed":1.0}"#
        ),
        Some(serde_json::json!({"speed": 1.5, "source": "book"}))
    );
    assert_eq!(
        call(
            converter_playback_speed_write_json_v1,
            r#"{"position":null,"speed":9}"#
        ),
        None
    );
}
