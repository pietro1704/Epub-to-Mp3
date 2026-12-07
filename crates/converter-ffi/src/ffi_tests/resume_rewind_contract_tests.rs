#[test]
fn playback_resume_rewind_json_steps_back_after_a_long_pause() {
    let request = CString::new(
        r#"{"pausedAtMs":0,"nowMs":86400000,"positionSeconds":100,"longRewindSeconds":60}"#,
    )
    .unwrap();
    unsafe {
        let raw = converter_playback_resume_rewind_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(
            reply,
            serde_json::json!({"pause": "long", "rewindSeconds": 60.0, "positionSeconds": 40.0})
        );
        let bad = CString::new(r#"{"positionSeconds":1}"#).unwrap();
        assert!(converter_playback_resume_rewind_json_v1(bad.as_ptr()).is_null());
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
        assert!(converter_playback_resume_rewind_json_v1(ptr::null()).is_null());

        let options = converter_playback_resume_rewind_options_json_v1();
        assert!(!options.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(options).to_str().unwrap()).unwrap();
        converter_string_free(options);
        assert_eq!(reply["options"], serde_json::json!([0, 5, 10, 15, 30, 60]));
        assert_eq!(reply["shortRewindSeconds"], 10);
        assert_eq!(reply["longRewindSeconds"], 30);
        assert_eq!(reply["microOptions"], serde_json::json!([0, 1, 2, 3, 5]));
        assert_eq!(reply["microRewindSeconds"], 2);
    }
}
