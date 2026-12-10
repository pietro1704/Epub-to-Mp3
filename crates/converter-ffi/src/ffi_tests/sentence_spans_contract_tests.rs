#[test]
fn sentence_timing_json_returns_spans_and_timing_or_a_stored_error() {
    let request =
        CString::new(r#"{"chapterIndex":4,"text":"Um. Dois.","durationSeconds":1}"#).unwrap();
    unsafe {
        let raw = converter_sentence_timing_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(reply["source"], "wpmEstimate");
        assert_eq!(reply["spans"][1]["id"], "4:1");
        assert_eq!(reply["spans"][1]["startChar"], 4);
        assert_eq!(reply["timing"][1]["endMs"], 1000);

        let bad = CString::new(r#"{"text":7}"#).unwrap();
        assert!(converter_sentence_timing_json_v1(bad.as_ptr()).is_null());
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
        assert!(converter_sentence_timing_json_v1(ptr::null()).is_null());
    }
}

#[test]
fn follow_target_page_turns_only_while_following_and_not_suspended() {
    assert_eq!(converter_follow_target_page_v1(false, 0, 2, true), 2);
    assert_eq!(converter_follow_target_page_v1(true, 0, 2, true), -1);
    assert_eq!(converter_follow_target_page_v1(false, 0, 2, false), -1);
    assert_eq!(converter_follow_target_page_v1(false, 2, 2, true), -1);
    assert_eq!(converter_follow_target_page_v1(false, 0, -1, true), -1);
    assert_eq!(converter_follow_target_page_v1(false, -3, 2, true), -1);
}
