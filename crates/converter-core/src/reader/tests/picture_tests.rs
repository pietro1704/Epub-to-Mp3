//! Parity with the iPhone reader for picture pages and publisher stylesheets.
use super::resource_tests::{book, PNG};
use super::*;
use base64::{engine::general_purpose::STANDARD, Engine};

fn page(head: &str, body: &str) -> String {
    format!("<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>x</title>{head}</head><body>{body}</body></html>")
}

fn pages_of(chapter: &SourceChapter) -> Vec<ReaderPage> {
    let request = serde_json::from_value(serde_json::json!({
        "version": 1, "html": chapter.html, "css": chapter.css, "text": chapter.text
    }))
    .unwrap();
    render_chapter(request).unwrap().pages
}

#[test]
fn a_cover_wrapped_in_svg_shows_its_picture_on_one_page() {
    let cover = page(
        "",
        r#"<div><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 1 1"><image width="1" height="1" xlink:href="images/dot.png"/></svg></div>"#,
    );
    let drawing = page(
        "",
        r#"<p>Words</p><svg xmlns="http://www.w3.org/2000/svg"><circle r="1"/></svg><svg xmlns="http://www.w3.org/2000/svg"><image href="https://tracker.invalid/a.png"/></svg>"#,
    );
    let png = STANDARD.decode(PNG).unwrap();
    let bytes = book(
        &[("cover.xhtml", &cover), ("one.xhtml", &drawing)],
        None,
        &[("images/dot.png", &png)],
    );
    let reader = resources::inspect(&bytes).unwrap();
    let pages = pages_of(&reader.chapters[0]);
    assert_eq!(pages.len(), 1);
    assert_eq!(
        pages[0].html.matches("<img").count(),
        1,
        "{}",
        pages[0].html
    );
    assert!(pages[0].html.contains("src=\"data:image/png;base64,"));
    assert!(!reader.chapters[1].html.contains("svg"));
    assert!(!reader.chapters[1].html.contains("<img"));
    assert!(!reader.chapters[1].html.contains("tracker"));
}

#[test]
fn blank_lines_around_a_title_page_picture_stay_on_its_page() {
    let title = page(
        "",
        r#"<p>&#160;</p><div class="plate"><img src="images/dot.png" alt=""/></div><p>&#160;</p><p><br/></p>"#,
    );
    let png = STANDARD.decode(PNG).unwrap();
    let bytes = book(
        &[("title.xhtml", &title)],
        None,
        &[("images/dot.png", &png)],
    );
    let reader = resources::inspect(&bytes).unwrap();
    let pages = pages_of(&reader.chapters[0]);
    assert_eq!(pages.len(), 1);
    assert!(pages[0].html.contains("<img"));
}

#[test]
fn publisher_rules_survive_at_rules_and_important_declarations() {
    let chapter = page(
        r#"<link rel="stylesheet" href="book.css"/>"#,
        r#"<p class="epigraph">Synthetic <span class="heavy">words</span></p>"#,
    );
    let css = b"@charset \"utf-8\";\n.epigraph { text-align: right }\n@namespace epub \"http://www.idpf.org/2007/ops\";\n.slanted { font-style: italic }\n@font-face { font-family: x; src: url(x.otf) }\n@media print { p { color: red } .paper { color: red } }\n.heavy { font-weight: bold !important }";
    let bytes = book(&[("one.xhtml", &chapter)], None, &[("book.css", css)]);
    let reader = resources::inspect(&bytes).unwrap();
    let css = &reader.chapters[0].css;
    assert!(css.contains(".epigraph { text-align: right }"), "{css}");
    assert!(css.contains(".slanted { font-style: italic }"), "{css}");
    assert!(css.contains(".heavy { font-weight: bold }"), "{css}");
    assert!(!css.contains("red"), "{css}");
    assert!(!css.contains('@') && !css.contains("url("), "{css}");
}

#[test]
fn indents_survive_a_byte_order_mark_comments_imports_and_print_blocks() {
    let chapter = page(
        r#"<link rel="stylesheet" href="book.css"/>"#,
        r#"<p class="indented">Synthetic words</p>"#,
    );
    let css = "\u{feff}@charset \"utf-8\";\n@import url(\"other.css\");\n/* } @media { */\n.indented { text-indent: 3em; margin-left: 2em }\n@media print { .indented { text-indent: 9em } }\n.after { margin: 0 }";
    let bytes = book(
        &[("one.xhtml", &chapter)],
        None,
        &[("book.css", css.as_bytes())],
    );
    let reader = resources::inspect(&bytes).unwrap();
    let css = &reader.chapters[0].css;
    assert!(
        css.contains(".indented { text-indent: 3em; margin-left: 2em }"),
        "{css}"
    );
    assert!(css.contains(".after { margin: 0 }"), "{css}");
    assert!(!css.contains("9em") && !css.contains('@'), "{css}");
}

#[test]
fn small_caps_longhand_survives_in_rules_and_inline_styles() {
    let mut input =
        super::request(r#"<p class="lead" style="font-variant-caps: all-small-caps">line</p>"#);
    input.css = Some(".lead { font-variant-caps: small-caps }".into());
    let css = super::render_chapter(input).unwrap().css;
    assert!(css.contains("font-variant-caps: small-caps"), "{css}");
    assert!(css.contains("font-variant-caps: all-small-caps"), "{css}");
}
