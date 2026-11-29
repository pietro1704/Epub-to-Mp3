//! Spine files versus TOC entries: continuations, title-only files and nav documents.
#[path = "../../tests/support/epub_fixture.rs"]
mod epub_fixture;
use super::{parse_epub, parse_epub_for_reader, Book, EpubReadLimits};
use std::io::Cursor;
use zip::write::SimpleFileOptions;

const BODY: &str = "Texto corrido do capitulo com frases suficientes para narrar.";

/// Builds an EPUB 2 book: `files` are (name, xhtml body) in spine order, `toc` is (title, href).
fn book(files: &[(&str, &str)], toc: &[(&str, &str)], extra: &[(&str, &str)]) -> Vec<u8> {
    book_in("", files, toc, extra)
}

fn book_in(
    language: &str,
    files: &[(&str, &str)],
    toc: &[(&str, &str)],
    extra: &[(&str, &str)],
) -> Vec<u8> {
    let manifest: String = files
        .iter()
        .map(|(n, _)| {
            format!(r#"<item id="{n}" href="{n}.xhtml" media-type="application/xhtml+xml"/>"#)
        })
        .collect();
    let spine: String = files
        .iter()
        .map(|(n, _)| format!(r#"<itemref idref="{n}"/>"#))
        .collect();
    let extra_manifest: String = extra
        .iter()
        .map(|(n, _)| format!(r#"<item id="{n}" href="{n}.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#))
        .collect();
    let points: String = toc
        .iter()
        .enumerate()
        .map(|(i, (t, h))| {
            format!(r#"<navPoint id="p{i}"><navLabel><text>{t}</text></navLabel><content src="{h}"/></navPoint>"#)
        })
        .collect();
    let opf = format!(
        r#"<package><metadata><title>T</title><language>{language}</language></metadata><manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>{manifest}{extra_manifest}</manifest><spine toc="ncx">{spine}</spine></package>"#
    );
    let ncx = format!(r#"<ncx><navMap>{points}</navMap></ncx>"#);
    let mut entries: Vec<(String, Vec<u8>)> = vec![
        ("META-INF/container.xml".into(), br#"<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>"#.to_vec()),
        ("OPS/package.opf".into(), opf.into_bytes()),
        ("OPS/toc.ncx".into(), ncx.into_bytes()),
    ];
    for (n, body) in files.iter().chain(extra.iter()) {
        entries.push((
            format!("OPS/{n}.xhtml"),
            format!("<html><body>{body}</body></html>").into_bytes(),
        ));
    }
    epub_fixture::epub_bytes(entries, SimpleFileOptions::default())
}

fn parsed(bytes: Vec<u8>) -> Book {
    parse_epub(Cursor::new(bytes)).unwrap()
}

#[test]
fn spine_file_without_toc_entry_continues_the_previous_chapter() {
    let one = format!("<h1>Um</h1><p>{BODY}</p>");
    let more = "<p>Continuacao sem entrada no sumario.</p>";
    let two = format!("<h1>Dois</h1><p>{BODY}</p>");
    let b = parsed(book(
        &[("a", &one), ("a2", more), ("b", &two)],
        &[("Um", "a.xhtml"), ("Dois", "b.xhtml")],
        &[],
    ));
    let names: Vec<&str> = b.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, ["Um", "Dois"], "{names:?}");
    let first = &b.chapters[0];
    assert!(
        first.text.ends_with("Continuacao sem entrada no sumario."),
        "{:?}",
        first.text
    );
    let last = *first.paragraph_ends.last().unwrap();
    assert_eq!(last, first.text.chars().count());
    assert!(
        first.paragraph_ends.windows(2).all(|w| w[0] < w[1]),
        "{:?}",
        first.paragraph_ends
    );
}

// Parse audit 2026-11-27: promotional pages and copyright files with no TOC entry were folded
// into the chapter before them. Only a file named like a part of that chapter continues it.
#[test]
fn unrelated_spine_files_without_a_toc_entry_stay_separate_chapters() {
    let one = format!("<h1>Um</h1><p>{BODY}</p>");
    let promo = format!("<h1>Outro Livro</h1><p>{BODY}</p>");
    let split = "<p>Continuacao do mesmo arquivo.</p>";
    let two = format!("<h1>Dois</h1><p>{BODY}</p>");
    let b = parsed(book(
        &[
            ("part0001_split_000", &one),
            ("part0001_split_001", split),
            ("promo", &promo),
            ("b", &two),
        ],
        &[("Um", "part0001_split_000.xhtml"), ("Dois", "b.xhtml")],
        &[],
    ));
    let names: Vec<&str> = b.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, ["Um", "Outro Livro", "Dois"], "{names:?}");
    assert!(b.chapters[0]
        .text
        .ends_with("Continuacao do mesmo arquivo."));
}

// Parse audit 2026-11-27: Part/Volume divider entries (image-only files) became unmapped and the
// dropped printed contents page carried no reason.
#[test]
fn skipped_documents_are_reported_and_empty_dividers_still_map() {
    let divider = r#"<p><img src="d.png" alt="Parte"/></p>"#;
    let one = format!("<h1>Um</h1><p>{BODY}</p>");
    let printed = r#"<nav epub:type="toc"><ol><li><a href="a.xhtml">Um</a></li></ol></nav>"#;
    let b = parsed(book(
        &[("div", divider), ("a", &one), ("sumario", printed)],
        &[("Parte I", "div.xhtml"), ("Um", "a.xhtml")],
        &[],
    ));
    let reasons: Vec<_> = b
        .skipped_documents
        .iter()
        .map(|d| (d.path.rsplit('/').next().unwrap(), d.reason))
        .collect();
    assert_eq!(
        reasons,
        [
            ("div.xhtml", "EMPTY_DOCUMENT"),
            ("sumario.xhtml", "TOC_DOCUMENT")
        ]
    );
    let check = crate::structure::verify_epub_toc(&b);
    assert_eq!((check.mapped_toc_items, check.total_toc_items), (2, 2));
    assert!(check.verified, "{:?}", check.warnings);
    assert_eq!(check.notes.len(), 2, "{:?}", check.notes);
}

#[test]
fn nav_document_is_not_narrated() {
    let one = format!("<h1>Um</h1><p>{BODY}</p>");
    let nav = r#"<nav epub:type="toc"><ol><li><a href="a.xhtml">Um</a></li></ol></nav><p>Sumario narrado por engano.</p>"#;
    let b = parsed(book(
        &[("a", &one), ("nav", nav)],
        &[("Um", "a.xhtml")],
        &[],
    ));
    assert!(
        b.chapters
            .iter()
            .all(|c| !c.text.contains("Sumario narrado")),
        "{:?}",
        b.chapters.iter().map(|c| &c.text).collect::<Vec<_>>()
    );
}

#[test]
fn image_divider_with_a_toc_entry_stays_a_chapter_in_reader_mode() {
    let img = r#"<p><img src="d.png" alt="Parte"/></p>"#;
    let bytes = book(
        &[("div", img), ("a", &format!("<h1>Um</h1><p>{BODY}</p>"))],
        &[("Parte", "div.xhtml"), ("Um", "a.xhtml")],
        &[],
    );
    let b = parse_epub_for_reader(Cursor::new(bytes), EpubReadLimits::default()).unwrap();
    let names: Vec<&str> = b.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, ["Parte", "Um"], "{names:?}");
}

// Parse audit #2 (a): an untitled file before the first TOC entry was named "Chapter N" after
// its spine index.
#[test]
fn untitled_front_file_is_not_named_after_its_spine_index() {
    let front = "<p>Dedicatoria do autor para a familia.</p>";
    let one = format!("<h1>Um</h1><p>{BODY}</p>");
    let b = parsed(book(
        &[("front", front), ("a", &one)],
        &[("Um", "a.xhtml")],
        &[],
    ));
    let first = &b.chapters[0].name;
    assert!(!first.starts_with("Chapter "), "{first:?}");
    assert!(first.starts_with("Dedicatoria"), "{first:?}");
}

// Parse audit #2 (b): numbered body files outside the TOC (part0008, part0009...) are parts of
// the TOC chapter before them, not new top-level chapters.
#[test]
fn numbered_body_files_outside_the_toc_continue_the_toc_chapter() {
    let one = format!("<h1>Obra</h1><p>{BODY}</p>");
    let b = parsed(book(
        &[
            ("part0001", &one),
            ("part0002", "<h2>Capitulo I</h2><p>Mais texto do livro.</p>"),
            (
                "part0003",
                "<h2>Capitulo II</h2><p>Mais texto do livro.</p>",
            ),
            ("part0100", "<h2>Capitulo C</h2><p>Mais texto do livro.</p>"),
        ],
        &[("Obra", "part0001.xhtml")],
        &[],
    ));
    assert_eq!(
        b.chapters.len(),
        1,
        "{:?}",
        b.chapters.iter().map(|c| &c.name).collect::<Vec<_>>()
    );
}

// Parse audit #2 (b): a separate untoc'd file never outranks the TOC entry above it.
#[test]
fn separate_untoc_file_is_not_shallower_than_the_toc_entry_above() {
    let one = format!("<h1>Um</h1><p>{BODY}</p>");
    let promo = format!("<h1>Outro Livro</h1><p>{BODY}</p>");
    let b = parsed(book(
        &[("a", &one), ("promo", &promo)],
        &[("Um", "a.xhtml")],
        &[],
    ));
    assert!(
        b.chapters[1].level >= b.chapters[0].level,
        "{:?}",
        b.chapters.iter().map(|c| c.level).collect::<Vec<_>>()
    );
}

/// A single spine item whose navigation lists only the book: the contents come from the
/// headings in the text, as anchors inside the one chapter of the file (no chapter shares a
/// source path, which clients rely on).
#[test]
fn single_file_without_chapter_division_builds_contents_from_heading_anchors() {
    let body = format!(
        "<h2>Capítulo 1</h2><p>{BODY}</p><h2>Capítulo 2</h2><p>{BODY}</p><h2>Capítulo 3</h2><p>{BODY}</p>"
    );
    let b = parsed(book(&[("all", &body)], &[("Livro", "all.xhtml")], &[]));
    assert_eq!(b.chapters.len(), 1, "one chapter per file");
    let toc: Vec<&str> = b.toc.iter().map(|item| item.title.as_str()).collect();
    assert_eq!(toc, ["Capítulo 1", "Capítulo 2", "Capítulo 3"], "{toc:?}");
    let chapter = &b.chapters[0];
    let text: Vec<char> = chapter.text.chars().collect();
    for item in &b.toc {
        let (file, fragment) = item.href.split_once('#').expect("anchored href");
        assert_eq!(file, chapter.source_path);
        let offset = chapter
            .anchors
            .iter()
            .find(|(id, _)| id == fragment)
            .unwrap_or_else(|| panic!("no anchor for {}", item.href))
            .1;
        let at: String = text[offset..]
            .iter()
            .take(item.title.chars().count())
            .collect();
        assert_eq!(at, item.title, "anchor must point at the heading text");
    }
}

/// A size-split edition whose chapters have no heading or number: each one is its own spine file
/// opening with a paragraph class used nowhere else, and the NCX names only the surrounding parts.
#[test]
fn untitled_chapter_files_the_ncx_skips_become_numbered_chapters() {
    let front = format!(r#"<p class="mid">Rosto</p><p class="body">{BODY}</p>"#);
    let opening = |n: u32| {
        format!(
            r#"<div><p class="epi">Epigrafe {n}. {BODY}</p><p class="by"><span>Fonte {n}</span></p><p class="first">{BODY}</p><p class="body">{BODY}</p></div>"#
        )
    };
    let size_split = format!(r#"<p class="body">Resto do capitulo. {BODY}</p>"#);
    let back = format!(r#"<p class="mid">Notas</p><p class="body">{BODY}</p>"#);
    let (one, two, three, four) = (opening(1), opening(2), opening(3), opening(4));
    let b = parsed(book_in(
        "pt-BR",
        &[
            ("index_split_000", &front),
            ("index_split_001", &one),
            ("index_split_002", &two),
            ("index_split_003", &size_split),
            ("index_split_004", &three),
            ("index_split_005", &four),
            ("index_split_006", &back),
        ],
        &[
            ("Abertura", "index_split_000.xhtml"),
            ("Livro", "index_split_001.xhtml"),
            ("Notas", "index_split_006.xhtml"),
        ],
        &[],
    ));
    let expected = [
        "Abertura",
        "Livro",
        "Capítulo 2",
        "Capítulo 3",
        "Capítulo 4",
        "Notas",
    ];
    let names: Vec<&str> = b.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, expected);
    let contents: Vec<&str> = b.toc.iter().map(|item| item.title.as_str()).collect();
    assert_eq!(contents, expected);
    for (item, chapter) in b.toc.iter().zip(&b.chapters) {
        // NCX hrefs stay relative to the package; generated ones use the archive path.
        assert!(chapter.source_path.ends_with(&item.href), "{}", item.title);
    }
    // A file split by size, with no chapter opening, still continues its chapter.
    assert!(b.chapters[2].text.contains("Resto do capitulo."));
    assert!(b.chapters[2].source_path.ends_with("index_split_002.xhtml"));
}

#[test]
fn files_split_by_size_that_open_with_body_paragraphs_stay_one_chapter() {
    let part = format!(r#"<p class="body">{BODY}</p><p class="body">{BODY}</p>"#);
    let b = parsed(book(
        &[
            ("index_split_000", &part),
            ("index_split_001", &part),
            ("index_split_002", &part),
            ("index_split_003", &part),
        ],
        &[("Livro", "index_split_000.xhtml")],
        &[],
    ));
    assert_eq!(b.chapters.len(), 1);
    assert_eq!(b.toc.len(), 1);
}

#[test]
fn reader_listening_keeps_one_chapter_per_file_with_the_same_contents() {
    let part = format!(r#"<p class="body">{BODY}</p>"#);
    let bytes = book(
        &[
            ("index_split_000", &part),
            ("index_split_001", &part),
            ("index_split_002", &part),
        ],
        &[("Livro", "index_split_000.xhtml")],
        &[],
    );
    let listening = super::parse_epub_per_file(Cursor::new(bytes.clone())).unwrap();
    assert_eq!(listening.chapters.len(), 3);
    assert!(listening.chapters[1]
        .source_path
        .ends_with("index_split_001.xhtml"));
    assert_eq!(listening.toc, parsed(bytes).toc);
}

#[test]
fn contents_hrefs_relative_to_an_ncx_in_a_subfolder_resolve() {
    let page = |title: &str| format!("<html><body><p>{title}. {BODY}</p></body></html>");
    let entries: Vec<(String, Vec<u8>)> = vec![
        ("META-INF/container.xml".into(), br#"<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>"#.to_vec()),
        ("OPS/package.opf".into(), br#"<package><metadata><title>T</title></metadata><manifest><item id="ncx" href="nav/toc.ncx" media-type="application/x-dtbncx+xml"/><item id="a" href="text/a.xhtml" media-type="application/xhtml+xml"/><item id="b" href="text/b.xhtml" media-type="application/xhtml+xml"/></manifest><spine toc="ncx"><itemref idref="a"/><itemref idref="b"/></spine></package>"#.to_vec()),
        ("OPS/nav/toc.ncx".into(), br#"<ncx><navMap><navPoint id="1"><navLabel><text>Primeiro</text></navLabel><content src="../text/a.xhtml"/></navPoint><navPoint id="2"><navLabel><text>Segundo</text></navLabel><content src="../text/b.xhtml#inicio"/></navPoint></navMap></ncx>"#.to_vec()),
        ("OPS/text/a.xhtml".into(), page("Um").into_bytes()),
        ("OPS/text/b.xhtml".into(), page("Dois").into_bytes()),
    ];
    let b = parsed(epub_fixture::epub_bytes(
        entries,
        SimpleFileOptions::default(),
    ));
    let names: Vec<&str> = b.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, ["Primeiro", "Segundo"]);
    let hrefs: Vec<&str> = b.toc.iter().map(|item| item.href.as_str()).collect();
    assert_eq!(hrefs, ["text/a.xhtml", "text/b.xhtml#inicio"]);
}

/// A link in the book can point at any element id, not only at a contents entry: the chapter
/// keeps where each id sits in its text so a client can stop on that page.
#[test]
fn body_ids_outside_the_contents_are_anchors_of_the_chapter() {
    let one = format!("<h1>Um</h1><p>{BODY}</p><p id=\"alvo\">Alvo aqui.</p><p>{BODY}</p>");
    let two = format!("<h1>Dois</h1><p>{BODY}</p>");
    let b = parsed(book(
        &[("a", &one), ("b", &two)],
        &[("Um", "a.xhtml"), ("Dois", "b.xhtml")],
        &[],
    ));
    let chapter = &b.chapters[0];
    let offset = chapter
        .anchors
        .iter()
        .find(|(id, _)| id == "alvo")
        .map(|(_, offset)| *offset)
        .expect("anchor for a body id");
    let text: String = chapter.text.chars().skip(offset).take(4).collect();
    assert_eq!(text, "Alvo");
}
