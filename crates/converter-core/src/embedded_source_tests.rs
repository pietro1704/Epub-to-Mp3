//! One parse, one language analysis and a bounded read per embedded request.
#[path = "../tests/support/epub_fixture.rs"]
mod epub_fixture;

use super::*;
use crate::paths::resolve_paths_from;
use std::{collections::HashMap, fs};

fn book(path: &Path) {
    let text = "A tarde caiu devagar sobre a casa do jardim e ninguém ousou romper o silêncio que se instalara entre as velhas paredes da aldeia.";
    let package = "<package xmlns:dc=\"x\"><metadata><dc:title>Source</dc:title><dc:language>pt-BR</dc:language></metadata><manifest><item id=\"a\" href=\"a.xhtml\" media-type=\"application/xhtml+xml\"/></manifest><spine><itemref idref=\"a\"/></spine></package>";
    let body = format!("<html><body><h1>Capítulo</h1><p>{text}</p></body></html>");
    let bytes = epub_fixture::epub_bytes(
        [
            (
                "META-INF/container.xml",
                "<container><rootfiles><rootfile full-path=\"content.opf\"/></rootfiles></container>",
            ),
            ("content.opf", package),
            ("a.xhtml", body.as_str()),
        ],
        zip::write::SimpleFileOptions::default(),
    );
    fs::write(path, bytes).unwrap();
}

fn config(root: &Path) -> AppConfig {
    AppConfig::from_paths(resolve_paths_from(
        HashMap::<String, String>::new(),
        root.to_path_buf(),
    ))
}

/// A selection whose model is absent: the request parses and analyses the book, then
/// fails at synthesis without any engine or network.
fn missing_model_options(root: &Path) -> EmbeddedConversionOptions {
    let model = root.join("absent-voice.onnx");
    EmbeddedConversionOptions {
        engine: Some("piper".into()),
        piper_model: Some(model.clone()),
        piper_config: Some(model.with_extension("onnx.json")),
        no_parallel: true,
        ..Default::default()
    }
}

#[test]
fn a_session_request_parses_its_book_once() {
    let root = tempfile::tempdir().unwrap();
    let input = root.path().join("book.epub");
    book(&input);
    let before = crate::book_input::source_parses_on_this_thread();
    let session = EmbeddedConversionSession::open(
        &input,
        missing_model_options(root.path()),
        config(root.path()),
    )
    .unwrap();
    let _ = session.convert();
    assert_eq!(
        crate::book_input::source_parses_on_this_thread() - before,
        1,
        "opening the session and converting it must share one parse"
    );
}

#[test]
fn the_language_analysis_of_an_unchanged_source_is_read_back() {
    let root = tempfile::tempdir().unwrap();
    let input = root.path().join("book.epub");
    book(&input);
    let session = EmbeddedConversionSession::open(
        &input,
        missing_model_options(root.path()),
        config(root.path()),
    )
    .unwrap();
    let _ = session.convert();
    let before = crate::language::book_analyses_on_this_thread();
    let _ = session.convert();
    // Each converted chapter still checks its own text; the whole-book sample is read back.
    assert_eq!(
        crate::language::book_analyses_on_this_thread() - before,
        session.metadata().chapters.len(),
        "a second request for the same source reads the stored whole-book analysis"
    );
}

#[test]
fn an_epub_over_the_input_limit_is_refused_before_it_is_read() {
    let root = tempfile::tempdir().unwrap();
    let input = root.path().join("huge.epub");
    // Sparse: the length is what matters, no 300 MiB are written.
    fs::File::create(&input)
        .unwrap()
        .set_len(300 * 1024 * 1024)
        .unwrap();
    let error = EmbeddedConversionSession::open(&input, Default::default(), config(root.path()))
        .expect_err("a 300 MiB EPUB must be refused");
    let message = error.message_with_code();
    assert!(message.contains("256 MiB"), "{message}");
    let error = crate::book_input::read_book_source(&input).expect_err("bounded read");
    assert!(error.to_string().contains("256 MiB"), "{error}");
}
