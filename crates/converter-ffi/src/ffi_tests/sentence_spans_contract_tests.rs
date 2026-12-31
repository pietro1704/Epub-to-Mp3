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
fn playback_clock_divides_by_speed_and_falls_back_to_normal_speed() {
    assert_eq!(converter_playback_clock_seconds_v1(90.0, 1.5), 60.0);
    for unusable in [0.0, -1.0, f64::NAN, f64::INFINITY] {
        assert_eq!(converter_playback_clock_seconds_v1(90.0, unusable), 90.0, "{unusable}");
    }
}

#[test]
fn playback_queue_insert_position_keeps_book_order_and_appends_without_a_queue() {
    let queued = [0, 20];
    unsafe {
        assert_eq!(converter_playback_queue_insert_position_v1(queued.as_ptr(), 2, 0, 1), 1);
        assert_eq!(converter_playback_queue_insert_position_v1(queued.as_ptr(), 2, 1, 1), 2);
        assert_eq!(converter_playback_queue_insert_position_v1(queued.as_ptr(), 2, -1, 1), 2);
        assert_eq!(converter_playback_queue_insert_position_v1(ptr::null(), 2, 0, 1), 2);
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
