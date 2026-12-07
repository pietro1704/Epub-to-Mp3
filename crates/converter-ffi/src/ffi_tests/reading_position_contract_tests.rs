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
        assert_eq!(reply, serde_json::json!({"write": false, "reason": "restore-pending"}));

        let bad = CString::new(r#"{"candidate":{"chapterIndex":0}}"#).unwrap();
        assert!(converter_reading_position_decide_save_json_v1(bad.as_ptr()).is_null());
        assert!(converter_reading_position_decide_save_json_v1(ptr::null()).is_null());

        let restore = CString::new(r#"{"savedChapterIndex":30,"chapterCount":20}"#).unwrap();
        let raw = converter_reading_position_restore_target_json_v1(restore.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(reply, serde_json::json!({"chapterIndex": 19, "exact": false}));
    }
}
