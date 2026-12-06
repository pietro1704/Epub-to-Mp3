#[test]
fn library_recent_order_json_puts_a_re_added_book_first_without_a_read_date() {
    let request = CString::new(
        r#"{"books":[{"id":"read","addedAt":100,"lastOpenedAt":500},{"id":"readded","addedAt":900}]}"#,
    )
    .unwrap();
    unsafe {
        let raw = converter_library_recent_order_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let reply: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(
            reply,
            serde_json::json!({"ids": ["readded", "read"], "lastReadAt": {"read": 500}})
        );
        let bad = CString::new(r#"{"books":[{"id":"x"}]}"#).unwrap();
        assert!(converter_library_recent_order_json_v1(bad.as_ptr()).is_null());
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
        assert!(converter_library_recent_order_json_v1(ptr::null()).is_null());
    }
}
