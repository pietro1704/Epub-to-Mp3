use super::*;
use std::ffi::{CStr, CString};

fn call(request: &str) -> Option<serde_json::Value> {
    let request = CString::new(request).unwrap();
    let result = unsafe { converter_public_books_json_v1(request.as_ptr()) };
    if result.is_null() {
        return None;
    }
    let json = unsafe { CStr::from_ptr(result) }
        .to_str()
        .unwrap()
        .to_owned();
    unsafe { converter_string_free(result) };
    Some(serde_json::from_str(&json).unwrap())
}

#[test]
fn public_books_answers_without_network_and_rejects_a_malformed_request() {
    let reply = call(r#"{"query":" ","cacheDir":"/nonexistent"}"#).unwrap();
    assert_eq!(reply["state"], "noResults");
    assert_eq!(reply["hasMore"], false);
    assert!(call("{}").is_none());
    unsafe {
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
    }
}
