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

#[test]
fn playback_auto_start_json_decides_and_names_its_default() {
    let request = CString::new(
        r#"{"coldOpen":true,"saved":{"chapterIndex":6,"positionSeconds":754.25},
            "firstChapterIndex":0,"lastChapterIndex":9,"targetSeconds":754.25,
            "targetExact":true,"loadedChapterIndex":6,"currentSeconds":0}"#,
    )
    .unwrap();
    unsafe {
        let raw = converter_playback_auto_start_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        // Absent setting: on. The seek has not landed (0 s): wait, never play from 0.
        assert_eq!(
            CStr::from_ptr(raw).to_str().unwrap(),
            r#"{"action":"wait","reason":"seek_pending"}"#
        );
        converter_string_free(raw);
        let bad = CString::new("{").unwrap();
        assert!(converter_playback_auto_start_json_v1(bad.as_ptr()).is_null());
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
        assert!(converter_playback_auto_start_json_v1(ptr::null()).is_null());
        let options = converter_playback_auto_start_options_json_v1();
        assert_eq!(
            CStr::from_ptr(options).to_str().unwrap(),
            r#"{"defaultEnabled":true}"#
        );
        converter_string_free(options);
    }
}

#[test]
fn playing_book_json_tells_whether_a_book_is_the_playing_one() {
    let same = CString::new(r#"{"playingBookId":"a","bookId":"a"}"#).unwrap();
    let other = CString::new(r#"{"playingBookId":"a","bookId":"b"}"#).unwrap();
    unsafe {
        let raw = converter_playing_book_json_v1(same.as_ptr());
        assert_eq!(
            CStr::from_ptr(raw).to_str().unwrap(),
            r#"{"isPlaying":true}"#
        );
        converter_string_free(raw);
        let raw = converter_playing_book_json_v1(other.as_ptr());
        assert_eq!(
            CStr::from_ptr(raw).to_str().unwrap(),
            r#"{"isPlaying":false}"#
        );
        converter_string_free(raw);
        assert!(converter_playing_book_json_v1(ptr::null()).is_null());
    }
}

#[test]
fn play_tap_json_decides_from_the_facts() {
    let request = CString::new(r#"{"isPlaying":false,"hasSnapshot":true,"readerChapterIndex":0,"hasPausedPlaybackToResume":false,"isSegmentMode":false,"hasPlayer":false,"currentChapterIndex":0,"playableChapterIndexes":[5]}"#).unwrap();
    unsafe {
        let raw = converter_play_tap_json_v1(request.as_ptr());
        assert_eq!(
            CStr::from_ptr(raw).to_str().unwrap(),
            r#"{"decision":"offerStartChoice"}"#
        );
        converter_string_free(raw);
        assert!(converter_play_tap_json_v1(ptr::null()).is_null());
    }
}

#[test]
fn keep_screen_on_defaults_off_and_holds_only_in_an_open_foreground_reader() {
    let on = CString::new(r#"{"enabled":true,"readerOpen":true,"foreground":true}"#).unwrap();
    let background =
        CString::new(r#"{"enabled":true,"readerOpen":true,"foreground":false}"#).unwrap();
    unsafe {
        let options = converter_keep_screen_on_options_json_v1();
        assert_eq!(
            CStr::from_ptr(options).to_str().unwrap(),
            r#"{"defaultEnabled":false}"#
        );
        converter_string_free(options);
        for (request, expected) in [
            (&on, r#"{"hold":true}"#),
            (&background, r#"{"hold":false}"#),
        ] {
            let answer = converter_keep_screen_on_json_v1(request.as_ptr());
            assert_eq!(CStr::from_ptr(answer).to_str().unwrap(), expected);
            converter_string_free(answer);
        }
        assert!(converter_keep_screen_on_json_v1(ptr::null()).is_null());
    }
}

#[test]
fn now_playing_leaf_json_names_the_nested_entry_and_its_own_times() {
    let request = CString::new(
        r##"{"toc":[{"title":"Part I","chapterIndex":1,"children":[
              {"title":"A","chapterIndex":1,"fragment":"a"},
              {"title":"B","chapterIndex":1,"fragment":"b"}]}],
            "anchors":{"1":{"a":100,"b":600}},
            "chapterIndex":1,"chapterTextLength":1000,"textOffset":700,
            "positionSeconds":70.0,"durationSeconds":100.0}"##,
    )
    .unwrap();
    unsafe {
        let raw = converter_now_playing_leaf_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(
            reply,
            serde_json::json!({"title":"B","number":"1.2","startSeconds":60.0,
                "endSeconds":100.0,"durationSeconds":40.0,"elapsedSeconds":10.0})
        );
        let bad = CString::new("{}").unwrap();
        assert!(converter_now_playing_leaf_json_v1(bad.as_ptr()).is_null());
        assert!(converter_now_playing_leaf_json_v1(ptr::null()).is_null());
    }
}
