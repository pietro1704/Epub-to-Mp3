#[test]
fn chapter_duration_estimates_json_computes_text_and_char_fallbacks() {
    let request = CString::new(
        r#"{"chapters":[{"index":0,"text":"nota de rodapé"},{"index":2,"chars":1500,"textOffset":300}]}"#,
    )
    .unwrap();
    unsafe {
        let raw = converter_chapter_duration_estimates_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        let seconds = reply["seconds"].as_array().unwrap();
        assert!((seconds[0].as_f64().unwrap() - 0.9).abs() < 1e-9);
        assert_eq!(seconds[1].as_f64().unwrap(), 80.0);
        assert!((reply["byIndex"]["0"].as_f64().unwrap() - 0.9).abs() < 1e-9);
        assert_eq!(reply["byIndex"]["2"].as_f64().unwrap(), 80.0);

        let bad = CString::new(r#"{"chapters":"nope"}"#).unwrap();
        assert!(converter_chapter_duration_estimates_json_v1(bad.as_ptr()).is_null());
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
        assert!(converter_chapter_duration_estimates_json_v1(ptr::null()).is_null());
    }
}
