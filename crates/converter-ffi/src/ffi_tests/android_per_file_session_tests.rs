#[path = "../../../converter-core/tests/support/epub_fixture.rs"]
mod epub_fixture;

#[test]
fn android_sessions_open_the_layout_the_caller_asks_for() {
    let page = "<html><body><p>Texto corrido do capitulo com frases suficientes.</p></body></html>";
    let entries = vec![
        ("META-INF/container.xml".to_owned(), r#"<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>"#.to_owned()),
        ("OPS/package.opf".to_owned(), r#"<package><metadata><title>T</title></metadata><manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="a" href="part_split_000.xhtml" media-type="application/xhtml+xml"/><item id="b" href="part_split_001.xhtml" media-type="application/xhtml+xml"/></manifest><spine toc="ncx"><itemref idref="a"/><itemref idref="b"/></spine></package>"#.to_owned()),
        ("OPS/toc.ncx".to_owned(), r#"<ncx><navMap><navPoint id="p"><navLabel><text>Only entry</text></navLabel><content src="part_split_000.xhtml"/></navPoint></navMap></ncx>"#.to_owned()),
        ("OPS/part_split_000.xhtml".to_owned(), page.to_owned()),
        ("OPS/part_split_001.xhtml".to_owned(), page.to_owned()),
    ];
    let book = tempfile::Builder::new().suffix(".epub").tempfile().unwrap();
    std::fs::write(
        book.path(),
        epub_fixture::epub_bytes(entries, zip::write::SimpleFileOptions::default()),
    )
    .unwrap();
    let path = CString::new(book.path().to_str().unwrap()).unwrap();
    let chapters = |per_file| unsafe {
        let session = open_android_session(&path, per_file);
        assert!(!session.is_null());
        let count = (*session).session.metadata().chapters.len();
        converter_session_free(session);
        count
    };

    assert_eq!(chapters(false), 1);
    assert_eq!(chapters(true), 2);
}
