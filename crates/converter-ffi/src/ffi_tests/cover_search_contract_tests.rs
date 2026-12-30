use super::*;
use std::ffi::{CStr, CString};

fn call(request: &str) -> Option<serde_json::Value> {
    let request = CString::new(request).unwrap();
    let result = unsafe { converter_cover_search_json_v1(request.as_ptr()) };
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
fn cover_search_plans_a_query_and_rejects_a_malformed_request() {
    let plan = call(r#"{"action":"plan","title":"Kenobi_z_library"}"#).unwrap();
    assert_eq!(plan["query"], "Kenobi");
    assert_eq!(plan["sources"][0], "book");
    assert!(call("{}").is_none());
    unsafe {
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
    }
}
