//! Red-first tests for CHAPTER-RANGE-BOOK-NUMBERING-20261210:
//! typed chapter ranges and picker labels always follow 1-based book numbering
//! (including nested numbers like `2.1`), never 0-based internal positions.
use converter_core::chapter_range::{
    chapter_range_json, chapter_range_options, format_chapter_range, parse_typed_chapter_range,
    ChapterRangeChapter, TypedChapterRange,
};
use serde_json::{json, Value};

fn chapter(index: &str, name: &str, level: u32) -> ChapterRangeChapter {
    ChapterRangeChapter {
        index: (!index.is_empty()).then(|| index.to_owned()),
        name: (!name.is_empty()).then(|| name.to_owned()),
        level,
    }
}

fn sample_book() -> Vec<ChapterRangeChapter> {
    vec![
        chapter("1", "Intro", 0),
        chapter("2", "Mercado", 0),
        chapter("2.1", "Frutas", 1),
        chapter("2.2", "Pães", 1),
        chapter("3", "Biblioteca", 0),
    ]
}

#[test]
fn choosing_first_chapter_writes_one_and_parses_one_not_zero() {
    let book = sample_book();
    let options = chapter_range_options(&book);
    assert_eq!(options[0].position, 0);
    assert_eq!(options[0].number, "1");
    assert_eq!(options[0].label, "1 Intro");

    assert_eq!(format_chapter_range(&book, 0, 0).unwrap(), "1");
    assert_eq!(
        parse_typed_chapter_range(&book, "1").unwrap(),
        TypedChapterRange::Range {
            start: 0,
            end: 0,
            text: "1".into(),
        }
    );
    assert!(
        parse_typed_chapter_range(&book, "0").is_err(),
        "0-based internal position must never be accepted in book numbering"
    );
    assert!(
        parse_typed_chapter_range(&book, "position:0").is_err(),
        "internal position: selector must never be accepted in typed UI ranges"
    );
}

#[test]
fn nested_chapters_format_and_parse_with_book_numbers() {
    let book = sample_book();
    assert_eq!(format_chapter_range(&book, 2, 2).unwrap(), "2.1");
    assert_eq!(format_chapter_range(&book, 0, 2).unwrap(), "1-2.1");
    assert_eq!(format_chapter_range(&book, 2, 4).unwrap(), "2.1-3");

    assert_eq!(
        parse_typed_chapter_range(&book, "2.1").unwrap(),
        TypedChapterRange::Range {
            start: 2,
            end: 2,
            text: "2.1".into(),
        }
    );
    assert_eq!(
        parse_typed_chapter_range(&book, "1-2.1").unwrap(),
        TypedChapterRange::Range {
            start: 0,
            end: 2,
            text: "1-2.1".into(),
        }
    );
    for syntax in ["2.1-3", "2.1..3", "2.1 - 3", "2.1–3"] {
        assert_eq!(
            parse_typed_chapter_range(&book, syntax).unwrap(),
            TypedChapterRange::Range {
                start: 2,
                end: 4,
                text: "2.1-3".into(),
            },
            "syntax {syntax}"
        );
    }
    assert!(
        parse_typed_chapter_range(&book, "4").is_err(),
        "4 is not a chapter number of this 5-entry book and must not fall back to position 4"
    );
}

#[test]
fn parent_without_own_chapter_selects_whole_subchapter_group() {
    let nested = vec![
        chapter("1", "Abertura", 0),
        chapter("2.1", "Frutas", 1),
        chapter("2.2", "Pães", 1),
        chapter("3", "Fim", 0),
    ];
    assert_eq!(
        parse_typed_chapter_range(&nested, "2").unwrap(),
        TypedChapterRange::Range {
            start: 1,
            end: 2,
            text: "2.1-2.2".into(),
        }
    );
    assert_eq!(
        parse_typed_chapter_range(&nested, "1-2").unwrap(),
        TypedChapterRange::Range {
            start: 0,
            end: 2,
            text: "1-2.2".into(),
        }
    );
    assert_eq!(
        parse_typed_chapter_range(&nested, "2-3").unwrap(),
        TypedChapterRange::Range {
            start: 1,
            end: 3,
            text: "2.1-3".into(),
        }
    );
}

#[test]
fn unnumbered_chapters_use_one_based_book_numbering() {
    let blank = vec![
        chapter("", "Cover", 0),
        chapter("", "Intro", 0),
        chapter("", "Story", 0),
    ];
    let options = chapter_range_options(&blank);
    assert_eq!(
        options
            .iter()
            .map(|o| o.label.as_str())
            .collect::<Vec<&str>>(),
        vec!["1 Cover", "2 Intro", "3 Story"]
    );
    assert_eq!(format_chapter_range(&blank, 0, 0).unwrap(), "1");
    assert_eq!(format_chapter_range(&blank, 0, 2).unwrap(), "1-3");
    assert_eq!(
        parse_typed_chapter_range(&blank, "1").unwrap(),
        TypedChapterRange::Range {
            start: 0,
            end: 0,
            text: "1".into(),
        }
    );
    assert!(parse_typed_chapter_range(&blank, "0").is_err());

    let named = vec![
        chapter("cover", "Cover", 0),
        chapter("preface", "Preface", 0),
        chapter("story", "Story", 0),
    ];
    assert_eq!(
        parse_typed_chapter_range(&named, "1").unwrap(),
        TypedChapterRange::Range {
            start: 0,
            end: 0,
            text: "cover".into(),
        }
    );
    assert!(parse_typed_chapter_range(&named, "0").is_err());
}

#[test]
fn empty_text_selects_all_and_invalid_ranges_are_rejected() {
    let book = sample_book();
    assert_eq!(
        parse_typed_chapter_range(&book, "").unwrap(),
        TypedChapterRange::All
    );
    assert_eq!(
        parse_typed_chapter_range(&book, "   ").unwrap(),
        TypedChapterRange::All
    );
    for invalid in ["3-1", "2.2-2.1", "1-", "-2", "1-2-3", "9.9", "..2", "2.."] {
        assert!(
            parse_typed_chapter_range(&book, invalid).is_err(),
            "expected error for {invalid}"
        );
    }
}

#[test]
fn without_chapter_list_accepts_one_based_positive_integers_only() {
    assert_eq!(
        parse_typed_chapter_range(&[], "").unwrap(),
        TypedChapterRange::All
    );
    assert_eq!(
        parse_typed_chapter_range(&[], "1").unwrap(),
        TypedChapterRange::Range {
            start: 0,
            end: 0,
            text: "1".into(),
        }
    );
    assert_eq!(
        parse_typed_chapter_range(&[], "1-3").unwrap(),
        TypedChapterRange::Range {
            start: 0,
            end: 2,
            text: "1-3".into(),
        }
    );
    for invalid in ["0", "0-2", "3-1", "2.1", "position:0"] {
        assert!(
            parse_typed_chapter_range(&[], invalid).is_err(),
            "expected error without chapter list for {invalid}"
        );
    }
}

#[test]
fn json_entrypoint_parses_formats_and_lists_book_numbered_options() {
    let chapters = json!([
        {"index": "1", "name": "Intro", "level": 0},
        {"index": "2", "name": "Mercado", "level": 0},
        {"index": "2.1", "name": "Frutas", "level": 1}
    ]);

    let formatted: Value = serde_json::from_str(
        &chapter_range_json(&json!({"chapters": chapters, "from": 0, "to": 0}).to_string())
            .unwrap(),
    )
    .unwrap();
    assert_eq!(formatted["all"], false);
    assert_eq!(formatted["start"], 0);
    assert_eq!(formatted["end"], 0);
    assert_eq!(formatted["text"], "1");
    assert!(formatted["error"].is_null());
    assert_eq!(formatted["options"][0]["label"], "1 Intro");
    assert_eq!(formatted["options"][2]["label"], "2.1 Frutas");

    let parsed: Value = serde_json::from_str(
        &chapter_range_json(&json!({"chapters": chapters, "text": "1-2.1"}).to_string()).unwrap(),
    )
    .unwrap();
    assert_eq!(parsed["all"], false);
    assert_eq!(parsed["start"], 0);
    assert_eq!(parsed["end"], 2);
    assert_eq!(parsed["text"], "1-2.1");
    assert!(parsed["error"].is_null());

    let rejected: Value = serde_json::from_str(
        &chapter_range_json(&json!({"chapters": chapters, "text": "0"}).to_string()).unwrap(),
    )
    .unwrap();
    assert_eq!(rejected["all"], false);
    assert!(rejected["start"].is_null());
    assert!(rejected["end"].is_null());
    assert!(rejected["error"].as_str().is_some_and(|e| !e.is_empty()));
    assert_eq!(rejected["options"].as_array().unwrap().len(), 3);
}

#[test]
fn a_hyphen_inside_a_typed_chapter_title_is_part_of_the_title() {
    let book = vec![
        chapter("1", "Após a chegada", 0),
        chapter("2", "Meio", 0),
        chapter("3", "Pós-guerra", 0),
    ];
    assert_eq!(
        parse_typed_chapter_range(&book, "Pós-guerra").unwrap(),
        TypedChapterRange::Range {
            start: 2,
            end: 2,
            text: "3".into(),
        }
    );
}

#[test]
fn real_ranges_with_a_hyphen_still_split() {
    let book = sample_book();
    assert_eq!(
        parse_typed_chapter_range(&book, "1-3").unwrap(),
        TypedChapterRange::Range {
            start: 0,
            end: 4,
            text: "1-3".into(),
        }
    );
    assert_eq!(
        parse_typed_chapter_range(&book, "2.1-2.2").unwrap(),
        TypedChapterRange::Range {
            start: 2,
            end: 3,
            text: "2.1-2.2".into(),
        }
    );
    assert_eq!(
        parse_typed_chapter_range(&book, "Intro - Biblioteca").unwrap(),
        TypedChapterRange::Range {
            start: 0,
            end: 4,
            text: "1-3".into(),
        }
    );
}
