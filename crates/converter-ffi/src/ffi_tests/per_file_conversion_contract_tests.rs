/// A session opened per file must synthesize the chapters it lists, and the folded layout of the
/// same book must be those chapters joined by single spaces: saved offsets are mapped on that.
#[test]
fn per_file_sessions_convert_the_chapters_they_list() {
    const BODY: &str = "Texto corrido do capitulo com frases suficientes para narrar.";
    let page = |lead: &str| format!("<html><body><p>{lead} {BODY}</p></body></html>");
    let entries = vec![
        ("META-INF/container.xml".to_owned(), r#"<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>"#.to_owned()),
        ("OPS/package.opf".to_owned(), r#"<package><metadata><title>T</title><language>pt-BR</language></metadata><manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="a" href="part_split_000.xhtml" media-type="application/xhtml+xml"/><item id="b" href="part_split_001.xhtml" media-type="application/xhtml+xml"/><item id="c" href="part_split_002.xhtml" media-type="application/xhtml+xml"/></manifest><spine toc="ncx"><itemref idref="a"/><itemref idref="b"/><itemref idref="c"/></spine></package>"#.to_owned()),
        ("OPS/toc.ncx".to_owned(), r#"<ncx><navMap><navPoint id="p"><navLabel><text>Only entry</text></navLabel><content src="part_split_000.xhtml"/></navPoint></navMap></ncx>"#.to_owned()),
        ("OPS/part_split_000.xhtml".to_owned(), page("Um.")),
        ("OPS/part_split_001.xhtml".to_owned(), page("Dois.")),
        ("OPS/part_split_002.xhtml".to_owned(), page("Tres.")),
    ];
    let book = tempfile::Builder::new().suffix(".epub").tempfile().unwrap();
    std::fs::write(
        book.path(),
        epub_fixture::epub_bytes(entries, zip::write::SimpleFileOptions::default()),
    )
    .unwrap();
    let input = CString::new(book.path().to_str().unwrap()).unwrap();
    let texts = |metadata: &serde_json::Value| -> Vec<String> {
        metadata["chapters"]
            .as_array()
            .unwrap()
            .iter()
            .map(|c| c["text"].as_str().unwrap().to_owned())
            .collect()
    };
    let folded = texts(&session_metadata_value(&book));

    let root = tempfile::tempdir().unwrap();
    let output = CString::new(root.path().join("per-file").to_str().unwrap()).unwrap();
    let calls = std::sync::atomic::AtomicUsize::new(0);
    unsafe {
        let session = converter_session_open_per_file_v1(input.as_ptr());
        assert!(!session.is_null());
        let raw = converter_session_metadata_json(session);
        let listed = texts(&serde_json::from_slice(CStr::from_ptr(raw).to_bytes()).unwrap());
        converter_string_free(raw);
        assert_eq!(listed.len(), 3);
        assert_eq!(folded, [listed.join(" ")]);
        assert!(converter_session_set_platform_tts_v1(
            session,
            Some(platform_test_speech),
            (&calls as *const std::sync::atomic::AtomicUsize)
                .cast_mut()
                .cast(),
        ));
        let control = FixtureJobControl::new();
        let options = CString::new(r#"{"engine":"system","language":"pt-BR"}"#).unwrap();
        let response = converter_session_convert_streaming_job_options_json_v1(
            session,
            output.as_ptr(),
            c"per-file".as_ptr(),
            options.as_ptr(),
            2,
            2,
            None,
            None,
            None,
            ptr::null_mut(),
            control.0,
        );
        assert!(
            !response.is_null(),
            "{:?}",
            CStr::from_ptr(converter_last_error())
        );
        let manifest: serde_json::Value =
            serde_json::from_slice(CStr::from_ptr(response).to_bytes()).unwrap();
        converter_string_free(response);
        converter_session_free(session);
        let chapters = manifest["manifest"]["chapters"].as_array().unwrap();
        assert_eq!(chapters.len(), 1, "{manifest}");
        assert_eq!(chapters[0]["sourceIndex"], 2, "{manifest}");
    }
}
