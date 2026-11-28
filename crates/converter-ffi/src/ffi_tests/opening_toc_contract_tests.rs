/// The session the Flutter clients open must list chapter files the navigation skips.
#[test]
fn session_metadata_lists_untitled_opening_files_the_navigation_skips() {
    const BODY: &str = "Texto corrido do capitulo com frases suficientes para narrar.";
    let opening = |n: u32| {
        format!(
            r#"<div><p class="epi">Epigrafe {n}. {BODY}</p><p class="by"><span>Fonte {n}</span></p><p class="first">{BODY}</p><p class="body">{BODY}</p></div>"#
        )
    };
    let files: Vec<(String, String)> = vec![
        ("index_split_000".into(), format!(r#"<p class="mid">Rosto</p><p class="body">{BODY}</p>"#)),
        ("index_split_001".into(), opening(1)),
        ("index_split_002".into(), opening(2)),
        ("index_split_003".into(), format!(r#"<p class="body">Resto do capitulo. {BODY}</p>"#)),
        ("index_split_004".into(), opening(3)),
        ("index_split_005".into(), opening(4)),
        ("index_split_006".into(), format!(r#"<p class="mid">Notas</p><p class="body">{BODY}</p>"#)),
    ];
    let manifest: String = files.iter().map(|(n, _)| format!(r#"<item id="{n}" href="{n}.xhtml" media-type="application/xhtml+xml"/>"#)).collect();
    let spine: String = files.iter().map(|(n, _)| format!(r#"<itemref idref="{n}"/>"#)).collect();
    let package = format!(
        r#"<package><metadata><title>T</title><language>pt-BR</language></metadata><manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>{manifest}</manifest><spine toc="ncx">{spine}</spine></package>"#
    );
    let points: String = [("Abertura", "index_split_000"), ("Livro", "index_split_001"), ("Notas", "index_split_006")]
        .iter()
        .enumerate()
        .map(|(i, (t, h))| format!(r#"<navPoint id="p{i}"><navLabel><text>{t}</text></navLabel><content src="{h}.xhtml"/></navPoint>"#))
        .collect();
    let mut entries = vec![
        ("META-INF/container.xml".to_owned(), r#"<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>"#.to_owned()),
        ("OPS/package.opf".to_owned(), package),
        ("OPS/toc.ncx".to_owned(), format!("<ncx><navMap>{points}</navMap></ncx>")),
    ];
    for (n, body) in &files {
        entries.push((format!("OPS/{n}.xhtml"), format!("<html><body>{body}</body></html>")));
    }
    let file = tempfile::Builder::new().suffix(".epub").tempfile().unwrap();
    std::fs::write(file.path(), epub_fixture::epub_bytes(entries, zip::write::SimpleFileOptions::default())).unwrap();

    let metadata = session_metadata_value(&file);
    let names: Vec<&str> = metadata["chapters"].as_array().unwrap().iter().map(|c| c["name"].as_str().unwrap()).collect();
    assert_eq!(names, ["Abertura", "Livro", "Capítulo 2", "Capítulo 3", "Capítulo 4", "Notas"]);
}
