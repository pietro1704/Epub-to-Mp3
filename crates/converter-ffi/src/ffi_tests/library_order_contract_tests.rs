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

#[test]
fn book_backup_exclusion_accepts_a_library_entry_and_rejects_bad_flags() {
    unsafe {
        let request = CString::new(
            r#"{"metadata":{"id":"book-a","title":"An older entry"},"excludedFromBackup":true}"#,
        )
        .unwrap();
        let raw = converter_library_book_backup_exclusion_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let response: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(
            response,
            serde_json::json!({
                "metadata": {"id":"book-a","title":"An older entry","excludedFromBackup":true},
                "excludedFromBackup":true
            })
        );

        for bad_json in [
            r#"{"metadata":{"id":"book-a","excludedFromBackup":"true"}}"#,
            r#"{"metadata":{"id":"book-a"},"excludedFromBackup":1}"#,
        ] {
            let bad = CString::new(bad_json).unwrap();
            assert!(converter_library_book_backup_exclusion_json_v1(bad.as_ptr()).is_null());
            let error = converter_last_error();
            assert!(!error.is_null());
            assert!(CStr::from_ptr(error).to_str().unwrap().contains("boolean"));
            converter_string_free(error);
        }
    }
}

#[test]
fn library_restore_plan_returns_books_and_rejects_foreign_manifests() {
    unsafe {
        let id = "a".repeat(32);
        let request = CString::new(format!(
            r#"{{"manifest":{{"format":"epubtomp3-library-backup","version":1,"books":[{{"id":"{id}","filePath":"books/{id}.epub"}}],"positions":{{}},"settings":{{"wpm":200}}}},"existingBookIds":[],"existingSettingKeys":[]}}"#
        ))
        .unwrap();
        let raw = converter_library_restore_plan_json_v1(request.as_ptr());
        assert!(!raw.is_null());
        let response: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(response["books"][0]["archivePath"], format!("books/{id}.epub"));
        assert_eq!(response["settings"]["wpm"], 200);

        let foreign = CString::new(
            r#"{"manifest":{"format":"other","version":1},"existingBookIds":[],"existingSettingKeys":[]}"#,
        )
        .unwrap();
        assert!(converter_library_restore_plan_json_v1(foreign.as_ptr()).is_null());
        converter_string_free(converter_last_error());
    }
}
