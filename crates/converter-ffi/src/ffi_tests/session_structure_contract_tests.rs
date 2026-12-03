fn session_json(
    file: &tempfile::NamedTempFile,
    read: unsafe extern "C" fn(*const ConverterSession) -> *mut c_char,
) -> String {
    let path = CString::new(file.path().to_str().unwrap()).unwrap();
    unsafe {
        let handle = converter_session_open(path.as_ptr());
        assert!(!handle.is_null());
        let raw = read(handle);
        assert!(!raw.is_null());
        let json = CStr::from_ptr(raw).to_str().unwrap().to_owned();
        converter_string_free(raw);
        converter_session_free(handle);
        json
    }
}

/// A client choosing chapters or showing titles gets a payload bounded by the chapter count,
/// not the megabytes of text a full metadata copy carries.
#[test]
fn session_structure_lists_chapters_without_their_text() {
    const CHAPTERS: usize = 40;
    let sentence = "The structure payload must never carry this sentence. ";
    let book = fixture_chapters_with_text(CHAPTERS, &sentence.repeat(500));

    let metadata = session_json(&book, converter_session_metadata_json);
    assert!(metadata.len() > 1_000_000, "fixture carries ~1 MB of text");

    let structure = session_json(&book, converter_session_structure_json);
    assert!(
        structure.len() < 8 * 1024,
        "structure payload is {} bytes",
        structure.len()
    );
    assert!(!structure.contains("never carry"));
    let value: serde_json::Value = serde_json::from_str(&structure).unwrap();
    assert_eq!(value["title"], "Test Book");
    let chapters = value["chapters"].as_array().unwrap();
    assert_eq!(chapters.len(), CHAPTERS);
    let mut keys: Vec<_> = chapters[0]
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    keys.sort_unstable();
    assert_eq!(keys, ["index", "level", "name", "sourcePath", "textChars"]);
    let full: serde_json::Value = serde_json::from_str(&metadata).unwrap();
    for (listed, full) in chapters.iter().zip(full["chapters"].as_array().unwrap()) {
        for key in keys.iter().copied() {
            assert_eq!(listed[key], full[key], "{key} matches the metadata");
        }
    }
}

#[test]
fn session_structure_rejects_a_null_handle() {
    unsafe {
        assert!(converter_session_structure_json(ptr::null()).is_null());
        let error = converter_last_error();
        assert!(!error.is_null());
        converter_string_free(error);
    }
}
