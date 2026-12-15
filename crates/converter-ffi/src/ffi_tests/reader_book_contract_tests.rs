#[test]
fn reader_book_json_serves_chapters_and_the_nested_contents() {
    let package = r#"<package><metadata><title>T</title><language>pt-BR</language></metadata><manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="a" href="a.xhtml" media-type="application/xhtml+xml"/><item id="b" href="b.xhtml" media-type="application/xhtml+xml"/></manifest><spine toc="ncx"><itemref idref="a"/><itemref idref="b"/></spine></package>"#;
    let ncx = r#"<ncx><navMap><navPoint id="p1"><navLabel><text>Um</text></navLabel><content src="a.xhtml"/><navPoint id="p2"><navLabel><text>Dois</text></navLabel><content src="b.xhtml#x"/></navPoint></navPoint></navMap></ncx>"#;
    let entries = vec![
        ("META-INF/container.xml".to_owned(), r#"<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>"#.to_owned()),
        ("OPS/package.opf".to_owned(), package.to_owned()),
        ("OPS/toc.ncx".to_owned(), ncx.to_owned()),
        ("OPS/a.xhtml".to_owned(), "<html><body><p>Texto um com frases.</p></body></html>".to_owned()),
        ("OPS/b.xhtml".to_owned(), r#"<html><body><p id="x">Texto dois com frases.</p></body></html>"#.to_owned()),
    ];
    let file = tempfile::Builder::new().suffix(".epub").tempfile().unwrap();
    std::fs::write(file.path(), epub_fixture::epub_bytes(entries, zip::write::SimpleFileOptions::default())).unwrap();
    let path = CString::new(file.path().to_str().unwrap()).unwrap();
    unsafe {
        let raw = converter_reader_book_json_v1(path.as_ptr());
        assert!(!raw.is_null());
        let book: serde_json::Value =
            serde_json::from_str(CStr::from_ptr(raw).to_str().unwrap()).unwrap();
        converter_string_free(raw);
        assert_eq!(book["chapters"].as_array().unwrap().len(), 2);
        assert_eq!(book["toc"][0]["title"], "Um");
        assert_eq!(book["toc"][0]["chapterIndex"], book["chapters"][0]["index"]);
        assert_eq!(book["toc"][0]["children"][0]["chapterIndex"], book["chapters"][1]["index"]);
        assert_eq!(book["toc"][0]["children"][0]["fragment"], "x");
        let missing = CString::new("/nonexistent/none.epub").unwrap();
        assert!(converter_reader_book_json_v1(missing.as_ptr()).is_null());
        assert!(!converter_last_error().is_null());
        assert!(converter_reader_book_json_v1(ptr::null()).is_null());
    }
}
