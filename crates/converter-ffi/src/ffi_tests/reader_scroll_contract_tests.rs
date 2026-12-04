
#[test]
fn reader_scroll_plan_json_serves_the_continuous_scroll_model() {
    let request = CString::new(
        r#"{"op":"resolve","window":{"first":1,"last":2},"heights":[0,1000,500],"windowOffset":1200}"#,
    )
    .unwrap();
    unsafe {
        let raw = converter_reader_scroll_plan_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(reply["position"]["chapter"], 2);
        assert_eq!(reply["position"]["offset"], 200.0);
        let bad = CString::new(r#"{"op":"nope"}"#).unwrap();
        assert!(converter_reader_scroll_plan_json_v1(bad.as_ptr()).is_null());
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
        assert!(converter_reader_scroll_plan_json_v1(ptr::null()).is_null());
    }
}
