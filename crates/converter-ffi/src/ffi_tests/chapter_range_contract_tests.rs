#[test]
fn chapter_range_json_uses_book_numbering_and_rejects_zero_based_input() {
    let format_request = CString::new(
        r#"{"chapters":[{"index":"1","name":"Intro","level":0},{"index":"2.1","name":"Frutas","level":1}],"from":0,"to":0}"#,
    )
    .unwrap();
    let parse_request = CString::new(
        r#"{"chapters":[{"index":"1","name":"Intro","level":0},{"index":"2.1","name":"Frutas","level":1}],"text":"1-2.1"}"#,
    )
    .unwrap();
    let zero_request =
        CString::new(r#"{"chapters":[{"index":"1","name":"Intro","level":0}],"text":"0"}"#)
            .unwrap();
    unsafe {
        let raw = converter_chapter_range_json_v1(format_request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(reply["text"], "1");
        assert_eq!(reply["start"], 0);
        assert_eq!(reply["end"], 0);
        assert_eq!(reply["options"][0]["label"], "1 Intro");

        let raw = converter_chapter_range_json_v1(parse_request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(reply["text"], "1-2.1");
        assert_eq!(reply["start"], 0);
        assert_eq!(reply["end"], 1);
        assert!(reply["error"].is_null());

        let raw = converter_chapter_range_json_v1(zero_request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert!(reply["start"].is_null());
        assert!(reply["error"].as_str().is_some_and(|e| !e.is_empty()));

        let bad = CString::new(r#"{"chapters":"nope"}"#).unwrap();
        assert!(converter_chapter_range_json_v1(bad.as_ptr()).is_null());
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
        assert!(converter_chapter_range_json_v1(ptr::null()).is_null());
    }
}
