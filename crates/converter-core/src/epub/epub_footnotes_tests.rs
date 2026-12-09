use super::tests::epub_fixture;
use super::{parse_epub, Footnote};
use std::io::Cursor;
use zip::write::SimpleFileOptions;

const CONTAINER: &str =
    r#"<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>"#;

fn package(spine: &[&str]) -> String {
    let items: String = spine
        .iter()
        .enumerate()
        .map(|(i, href)| {
            format!(r#"<item id="c{i}" href="{href}" media-type="application/xhtml+xml"/>"#)
        })
        .collect();
    let refs: String = (0..spine.len())
        .map(|i| format!(r#"<itemref idref="c{i}"/>"#))
        .collect();
    format!(
        r#"<package><metadata><title>Notes</title></metadata><manifest>{items}</manifest><spine>{refs}</spine></package>"#
    )
}

fn book(documents: Vec<(&str, String)>, spine: &[&str]) -> crate::epub::Book {
    let package = package(spine);
    let mut entries: Vec<(String, Vec<u8>)> = vec![
        (
            "META-INF/container.xml".into(),
            CONTAINER.as_bytes().to_vec(),
        ),
        ("OPS/package.opf".into(), package.into_bytes()),
    ];
    for (path, body) in documents {
        entries.push((path.into(), body.into_bytes()));
    }
    parse_epub(Cursor::new(epub_fixture::epub_bytes(
        entries,
        SimpleFileOptions::default(),
    )))
    .unwrap()
}

fn note(number: &str, text: &str) -> Footnote {
    Footnote {
        number: Some(number.into()),
        text: text.into(),
    }
}

#[test]
fn extracts_a_note_in_the_same_chapter() {
    let html = r##"<html><body><h1>One</h1><p>Claim<a href="#note1">1</a>.</p>
        <aside id="note1"><p>The   source
        is cited.</p></aside></body></html>"##;
    let book = book(vec![("OPS/a.xhtml", html.into())], &["a.xhtml"]);
    assert_eq!(
        book.chapters[0].footnotes,
        vec![note("1", "The source is cited.")]
    );
}

#[test]
fn extracts_notes_from_a_separate_file_with_relative_paths() {
    let chapter = r##"<html><body><h1>One</h1><p>A<a href="../OPS/notes.xhtml#note-2">2</a>
        B<a href="notes.xhtml#note-3">[3]</a></p></body></html>"##;
    let notes = r##"<html><body><ol><li id="note-2">Second note.</li>
        <li id="note-3"><b>Third</b> note.</li></ol></body></html>"##;
    let book = book(
        vec![
            ("OPS/a.xhtml", chapter.into()),
            ("OPS/notes.xhtml", notes.into()),
        ],
        &["a.xhtml", "notes.xhtml"],
    );
    assert_eq!(
        book.chapters[0].footnotes,
        vec![note("2", "Second note."), note("[3]", "Third note.")]
    );
}

#[test]
fn ignores_ordinary_links_and_chapters_without_notes() {
    let linked = r##"<html><body><h1>One</h1><p><a href="#intro">see intro</a>
        <a href="https://example.com/#footnote">web</a><a href="other.xhtml#part">next</a></p>
        <p id="intro">Intro.</p></body></html>"##;
    let plain = "<html><body><h1>Two</h1><p>No links.</p></body></html>";
    let book = book(
        vec![
            ("OPS/a.xhtml", linked.into()),
            ("OPS/b.xhtml", plain.into()),
        ],
        &["a.xhtml", "b.xhtml"],
    );
    assert!(book.chapters[0].footnotes.is_empty());
    assert!(book.chapters[1].footnotes.is_empty());
}

#[test]
fn skips_missing_targets_and_deduplicates_repeated_references() {
    let html = r##"<html><body><h1>One</h1>
        <p>X<a href="#note1">1</a> Y<a href="#note1">1</a> Z<a href="missing.xhtml#note9">9</a>
        <a href="#note-nowhere">7</a></p><div id="note1">Only once.</div></body></html>"##;
    let book = book(vec![("OPS/a.xhtml", html.into())], &["a.xhtml"]);
    assert_eq!(book.chapters[0].footnotes, vec![note("1", "Only once.")]);
}

#[test]
fn drops_empty_notes_and_labels_and_cuts_long_bodies_on_a_character_boundary() {
    let long = "é".repeat(10_000);
    let html = format!(
        r##"<html><body><h1>One</h1><p><a href="#note1"></a><a href="#note2">2</a><a href="#note3">3</a></p>
        <div id="note1">Unlabelled note.</div><div id="note2"> </div><div id="note3">{long}</div></body></html>"##
    );
    let book = book(vec![("OPS/a.xhtml", html)], &["a.xhtml"]);
    let notes = &book.chapters[0].footnotes;
    assert_eq!(notes.len(), 2);
    assert_eq!(
        notes[0],
        Footnote {
            number: None,
            text: "Unlabelled note.".into()
        }
    );
    assert_eq!(notes[1].number.as_deref(), Some("3"));
    assert!(notes[1].text.len() <= 8 * 1024 && notes[1].text.chars().all(|c| c == 'é'));
}

#[test]
fn refuses_targets_outside_the_archive_and_absolute_paths() {
    let html = r##"<html><body><h1>One</h1><p><a href="../../secret.xhtml#footnote">1</a>
        <a href="/abs/notes.xhtml#footnote">2</a></p></body></html>"##;
    let book = book(vec![("OPS/a.xhtml", html.into())], &["a.xhtml"]);
    assert!(book.chapters[0].footnotes.is_empty());
}

#[test]
fn only_note_like_targets_count_like_the_apple_fallback() {
    let html = r##"<html><body><h1>One</h1><p><a href="#fn1">1</a><a href="#ref7">7</a></p>
        <div id="fn1">Unmarked id.</div><div id="ref7">Also unmarked.</div></body></html>"##;
    let book = book(vec![("OPS/a.xhtml", html.into())], &["a.xhtml"]);
    assert!(book.chapters[0].footnotes.is_empty());
}

// A Portuguese book shaped like "Jardim das Aflições": references marked by epub:type with
// short ids, note bodies in <aside epub:type="footnote"> at the end of the chapter.
const JARDIM: &str = r##"<html xmlns:epub="http://www.idpf.org/2007/ops"><body><h1>Capítulo 1</h1>
    <p>A casa ficava no fim da rua.<a epub:type="noteref" href="#n1">1</a> O jardim era grande.</p>
    <p>Ninguém passava por ali.</p>
    <p>O velho abriu o portão.<a role="doc-noteref" href="#n2">2</a> A tarde seguiu.</p>
    <aside epub:type="footnote" id="n1"><p>1 A primeira nota explica a origem.</p></aside>
    <aside epub:type="footnote" id="n2"><p>2 A segunda nota cita o livro.</p></aside>
    </body></html>"##;

#[test]
fn marked_references_with_short_ids_become_note_marks_with_their_bodies() {
    let book = book(vec![("OPS/a.xhtml", JARDIM.into())], &["a.xhtml"]);
    let chapter = &book.chapters[0];
    assert_eq!(chapter.note_marks.len(), 2, "{:?}", chapter.note_marks);
    for mark in &chapter.note_marks {
        let body = mark.body.clone().expect("the body is in the same document");
        let read: String = chapter
            .text
            .chars()
            .skip(body.start)
            .take(body.len())
            .collect();
        assert!(
            read.ends_with(&mark.text[2..]),
            "{read:?} vs {:?}",
            mark.text
        );
        assert!(mark.reference_end < body.start);
    }
}

#[test]
fn the_spoken_layer_reads_each_note_once_at_its_reference() {
    use crate::epub::footnote_narration::SpokenChapter;
    use crate::tts_preferences::FootnoteNarration;
    let book = book(vec![("OPS/a.xhtml", JARDIM.into())], &["a.xhtml"]);
    let chapter = &book.chapters[0];
    let spoken = SpokenChapter::derive(
        &chapter.text,
        0,
        &chapter.paragraph_ends,
        &chapter.heading_ends,
        &chapter.note_marks,
        FootnoteNarration::Inline,
        Some("pt-BR"),
    )
    .expect("notes are narrated");
    for number in [1, 2] {
        assert!(spoken
            .text
            .contains(&format!("Início da nota de rodapé {number}.")));
        assert!(spoken
            .text
            .contains(&format!("Fim da nota de rodapé {number}.")));
    }
    assert_eq!(
        spoken
            .text
            .matches("A primeira nota explica a origem.")
            .count(),
        1
    );
    assert_eq!(
        spoken.text.matches("A segunda nota cita o livro.").count(),
        1
    );
    // The bodies no longer trail the chapter: the last words are the end of the last paragraph.
    assert!(
        spoken.text.trim_end().ends_with("A tarde seguiu."),
        "{}",
        spoken.text
    );
    assert_eq!(spoken.note_edges.len(), 4);
}

// Calibre/InDesign export: the id sits on the number link inside the note paragraph, and the
// note text follows it as a sibling (`<p><a id="footnote-2">2</a> Body</p>`), not inside the element.
const ANCHOR_ID_NOTES: &str = r##"<html xmlns:epub="http://www.idpf.org/2007/ops"><body>
    <p>First claim.<sup><a href="#footnote-1" id="footnote-1-backlink">1</a></sup></p>
    <p>Second claim with <em>emphasis</em>.<sup><a href="#footnote-2" id="footnote-2-backlink">2</a></sup> More text.</p>
    <div>
      <p class="footnote"><a href="#footnote-1-backlink" id="footnote-1">1</a> Alpha source, Some City, 1999.</p>
      <p class="footnote"><a href="#footnote-2-backlink" id="footnote-2">2</a> Beta <em>Journal</em> 2004.</p>
    </div></body></html>"##;

#[test]
fn a_note_whose_id_sits_on_the_number_link_keeps_the_text_after_it() {
    let book = book(vec![("OPS/a.xhtml", ANCHOR_ID_NOTES.into())], &["a.xhtml"]);
    let chapter = &book.chapters[0];
    assert_eq!(
        chapter.footnotes,
        vec![
            note("1", "Alpha source, Some City, 1999."),
            note("2", "Beta Journal 2004."),
        ]
    );
    assert_eq!(chapter.note_marks.len(), 2, "{:?}", chapter.note_marks);
    for mark in &chapter.note_marks {
        let body = mark.body.clone().expect("the body is in the same document");
        let read: String = chapter
            .text
            .chars()
            .skip(body.start)
            .take(body.len())
            .collect();
        assert!(read.ends_with(&mark.text), "{read:?} vs {:?}", mark.text);
    }
}

#[test]
fn the_spoken_layer_reads_a_note_whose_id_sits_on_the_number_link() {
    use crate::epub::footnote_narration::SpokenChapter;
    use crate::tts_preferences::FootnoteNarration;
    let book = book(vec![("OPS/a.xhtml", ANCHOR_ID_NOTES.into())], &["a.xhtml"]);
    let chapter = &book.chapters[0];
    let spoken = SpokenChapter::derive(
        &chapter.text,
        0,
        &chapter.paragraph_ends,
        &chapter.heading_ends,
        &chapter.note_marks,
        FootnoteNarration::Inline,
        Some("pt-BR"),
    )
    .expect("notes are narrated");
    assert!(
        spoken
            .text
            .contains("Início da nota de rodapé 2. Beta Journal 2004. Fim da nota de rodapé 2."),
        "{}",
        spoken.text
    );
    assert_eq!(spoken.text.matches("Beta Journal 2004.").count(), 1);
    assert!(
        spoken.text.trim_end().ends_with("More text."),
        "{}",
        spoken.text
    );
}

#[test]
fn a_number_only_note_is_not_narrated_as_an_empty_note() {
    use crate::epub::footnote_narration::SpokenChapter;
    use crate::tts_preferences::FootnoteNarration;
    let html = r##"<html><body><p>Claim.<sup><a href="#footnote-9" id="b9">9</a></sup></p>
        <p><a href="#b9" id="footnote-9">9</a></p></body></html>"##;
    let book = book(vec![("OPS/a.xhtml", html.into())], &["a.xhtml"]);
    let chapter = &book.chapters[0];
    assert!(chapter.footnotes.is_empty(), "{:?}", chapter.footnotes);
    let spoken = SpokenChapter::derive(
        &chapter.text,
        0,
        &chapter.paragraph_ends,
        &chapter.heading_ends,
        &chapter.note_marks,
        FootnoteNarration::Inline,
        Some("pt-BR"),
    );
    assert!(spoken.map_or(true, |s| !s.text.contains("Início da nota")));
}

/// NOTE-SHEET-CROSSREF-KEEPS-JUMP: the chapter names the links that lead to a note, so a client
/// can tell a footnote from a plain cross-reference without guessing.
#[test]
fn note_links_name_note_hrefs_and_leave_cross_references_out() {
    let a = r##"<html><body><h1>One</h1>
        <p>See <a href="#t">the table</a>, <a href="#f">the figure</a>, <a href="#k">1</a>,
        <a href="b.xhtml#e">the end</a>, <a href="b.xhtml#s">the section</a>,
        <a epub:type="noteref" href="#g">x</a>.</p>
        <p id="t">Invented table values.</p>
        <aside epub:type="footnote" id="f"><p>Invented figure note.</p></aside>
        <p id="k">Invented numbered note.</p>
        <p id="g">Invented noteref target.</p></body></html>"##;
    let b = r##"<html><body><h1>Two</h1>
        <p epub:type="endnote" id="e">Invented endnote.</p>
        <p id="s">Invented section.</p></body></html>"##;
    let book = book(
        vec![("OPS/a.xhtml", a.into()), ("OPS/b.xhtml", b.into())],
        &["a.xhtml", "b.xhtml"],
    );
    let mut links = book.chapters[0].note_links.clone();
    links.sort();
    assert_eq!(links, vec!["#f", "#g", "#k", "b.xhtml#e"]);
}
