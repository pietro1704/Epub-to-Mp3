//! PDF-OCR-IMAGE-PAGES (c): the sidecar keeps where each recognised word sits.
use converter_core::ocr_pages::{OcrPages, OcrWord};

const WORD: OcrWord = OcrWord {
    start: 0,
    length: 5,
    x: 0.1,
    y: 0.8,
    width: 0.2,
    height: 0.05,
};

#[test]
fn word_positions_survive_a_reload_and_follow_their_page_text() {
    let directory = tempfile::tempdir().unwrap();
    let book = directory.path().join("scan.pdf");
    let mut pages = OcrPages::default();
    pages.set(2, "hello");
    pages.set_words(2, vec![WORD]);
    pages.set_words(3, vec![WORD]);
    pages.save(&book).unwrap();

    let mut loaded = OcrPages::load(&book).unwrap();

    assert_eq!(loaded.words.get(&2), Some(&vec![WORD]));
    assert!(
        !loaded.words.contains_key(&3),
        "a page without text keeps no positions"
    );
    loaded.set(2, "other text");
    assert!(
        loaded.words.is_empty(),
        "new text invalidates old positions"
    );
}
