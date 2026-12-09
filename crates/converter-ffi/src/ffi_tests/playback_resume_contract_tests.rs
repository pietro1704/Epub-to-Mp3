#[test]
fn playback_resume_restore_target_json_keeps_the_saved_chapter_and_time() {
    let request = CString::new(
        r#"{"saved":{"chapterIndex":6,"positionSeconds":754.25,"textOffset":0},
            "queue":[{"chapterIndex":0},{"chapterIndex":6}]}"#,
    )
    .unwrap();
    let missing = CString::new(
        r#"{"saved":{"chapterIndex":6,"positionSeconds":754.25,"textOffset":0},
            "queue":[{"chapterIndex":0}]}"#,
    )
    .unwrap();
    unsafe {
        let raw = converter_playback_resume_restore_target_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(
            reply,
            serde_json::json!({"queueIndex": 1, "positionSeconds": 754.25, "exact": true})
        );
        let raw = converter_playback_resume_restore_target_json_v1(missing.as_ptr());
        assert!(!raw.is_null());
        assert_eq!(CStr::from_ptr(raw).to_str().unwrap(), "null");
        converter_string_free(raw);
        let bad = CString::new(r#"{"saved":{}}"#).unwrap();
        assert!(converter_playback_resume_restore_target_json_v1(bad.as_ptr()).is_null());
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
        assert!(converter_playback_resume_restore_target_json_v1(ptr::null()).is_null());
    }
}
