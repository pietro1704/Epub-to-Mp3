use super::*;

#[test]
fn preformatted_whitespace_before_inline_content_keeps_its_text_offsets() {
    let mut input = request("<pre>  \n<span>😀code</span>\n  </pre>");
    input.search_text = "code".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(chapter.text, "  \n😀code\n  ");
    assert_eq!(chapter.search_matches[0].start, 5);
    assert_eq!(chapter.search_matches[0].end, 9);
    assert!(joined(&chapter).contains("<pre>  \n<span>"));
    assert_eq!(chapter.pages[0].end, chapter.text.encode_utf16().count());
}

#[test]
fn astral_combining_and_cross_node_matches_share_one_axis() {
    let mut input = request("<p>Olá 😀 <em>ca</em>fé e\u{301}.</p>");
    input.search_text = "CAFÉ".into();
    input.audio_text = "😀 café".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(chapter.text, "Olá 😀 café e\u{301}.");
    assert_eq!(chapter.offset_unit, "utf16");
    assert_eq!(
        (
            chapter.search_matches[0].start,
            chapter.search_matches[0].end
        ),
        (7, 11)
    );
    let audio = chapter.audio_match.as_ref().unwrap();
    assert_eq!((audio.start, audio.end), (4, 11));
    let html = joined(&chapter);
    assert!(html
        .contains("<em><mark data-reader-search=\"0\" data-reader-audio=\"true\">ca</mark></em>"));
    assert!(html.contains("data-reader-audio=\"true\">fé</mark>"));
    assert_eq!(chapter.pages[0].end, chapter.text.encode_utf16().count());
    let mut input = request("<p>😀 e\u{301} e\u{301}</p>");
    input.search_text = "e\u{301}".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(
        chapter
            .search_matches
            .iter()
            .map(|m| (m.start, m.end))
            .collect::<Vec<_>>(),
        [(3, 5), (6, 8)]
    );
}

#[test]
fn matching_is_literal_nonoverlapping_and_cannot_split_case_expansion() {
    let mut input = request("<p>aaaa İ i\u{307} [x]. 😀😀</p>");
    input.search_text = "aa".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(
        chapter
            .search_matches
            .iter()
            .map(|m| (m.start, m.end))
            .collect::<Vec<_>>(),
        [(0, 2), (2, 4)]
    );
    let mut input = request("<p>İ i\u{307}</p>");
    input.search_text = "i".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(chapter.search_matches.len(), 1);
    assert_eq!(
        (
            chapter.search_matches[0].start,
            chapter.search_matches[0].end
        ),
        (2, 3)
    );
    let mut input = request("<p>İ</p>");
    input.search_text = "i\u{307}".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(
        (
            chapter.search_matches[0].start,
            chapter.search_matches[0].end
        ),
        (0, 1)
    );
    let mut input = request("<p>[x].* [X].*</p>");
    input.search_text = "[x].*".into();
    input.audio_text = "absent".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(chapter.search_matches.len(), 2);
    assert!(chapter.audio_match.is_none());
}

#[test]
fn long_blocks_remain_whole_and_cross_page_highlights_use_start_page() {
    let long = "x".repeat(2300);
    let mut input = request(&format!("<p>{long}ab</p><p>cd and rest</p>"));
    input.search_text = "ab\ncd".into();
    input.audio_text = "ab\ncd".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(chapter.pages.len(), 2);
    assert_eq!((chapter.pages[0].start, chapter.pages[0].end), (0, 2302));
    assert_eq!(chapter.pages[1].start, 2302);
    assert!(chapter.pages[0].html.contains(&long));
    assert!(chapter
        .pages
        .iter()
        .all(|page| page.html.contains("data-reader-search=\"0\"")));
    assert_eq!(chapter.search_matches[0].page_index, 0);
    assert_eq!(chapter.audio_match.unwrap().page_index, 0);
    assert_eq!(chapter.text, format!("{long}ab\ncd and rest"));
}

#[test]
fn narration_is_found_across_the_alt_text_of_a_picture_that_cannot_be_shown() {
    let mut input = request("<p>antes <img src=\"missing.png\" alt=\"Figura\"> depois 😀</p>");
    input.audio_text = "antes depois 😀".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(chapter.text, "antes Figura depois 😀");
    let audio = chapter
        .audio_match
        .expect("the narrated segment is on the page");
    assert_eq!((audio.start, audio.end), (0, 22));
}

#[test]
fn typography_changes_block_grouping_without_changing_text() {
    let html = format!(
        "<p>{}</p><p>{}</p><p>{}</p>",
        "a".repeat(1000),
        "b".repeat(1000),
        "c".repeat(1000)
    );
    let standard = render(&html);
    assert_eq!(standard.pages.len(), 2);
    let mut input = request(&html);
    input.preferences = ReaderPreferences {
        font_scale: 1.4,
        width_rem: 34.0,
        line_height: 2.1,
    };
    let narrow = render_chapter(input).unwrap();
    assert_eq!(narrow.pages.len(), 3);
    assert_eq!(narrow.text, standard.text);
    let mut input = request(&html);
    input.preferences = ReaderPreferences {
        font_scale: 0.9,
        width_rem: 68.0,
        line_height: 1.45,
    };
    assert_eq!(render_chapter(input).unwrap().pages.len(), 1);
}

#[test]
fn wrapper_language_direction_and_anchor_identity_survive_pagination() {
    let html = format!("<html lang=\"pt-BR\"><body dir=\"rtl\" style=\"text-align: right\"><section id=\"whole\"><p id=\"first\">{}</p><p id=\"second\"><a name=\"alias\"></a>end</p></section></body></html>", "x".repeat(2300));
    let chapter = render(&html);
    assert_eq!(chapter.pages.len(), 2);
    for page in &chapter.pages {
        assert!(page.html.contains("lang=\"pt-BR\""));
        assert!(page.html.contains("dir=\"rtl\""));
        assert!(page.html.contains("reader-inline-0"));
        assert!(!page.html.contains("style="));
    }
    assert!(chapter.css.contains("text-align: right"));
    assert!(chapter.pages[0].html.contains("id=\"whole\""));
    assert!(!chapter.pages[1].html.contains("id=\"whole\""));
    let anchors = chapter
        .anchors
        .iter()
        .map(|a| (a.id.as_str(), a.page_index))
        .collect::<Vec<_>>();
    assert_eq!(
        anchors,
        [("whole", 0), ("first", 0), ("second", 1), ("alias", 1)]
    );
}

#[test]
fn inline_spaces_preformatted_text_and_repaired_tables_remain_readable() {
    let chapter =
        render("<b>one</b> <i>two</i><pre>  exact\n line  </pre><table><tr><td>A<td>B</table>");
    assert_eq!(chapter.text, "one two\n  exact\n line  \nA\nB");
    let html = joined(&chapter);
    assert!(html.contains("<b>one</b> <i>two</i>"));
    assert!(html.contains("<tbody><tr><td>A</td><td>B</td></tr></tbody>"));
}

#[test]
fn structural_separators_prevent_artificial_matches_without_extra_markup() {
    let html = "<p>😀ab</p><p>cd<br>ef <em>gh</em></p>";
    let mut input = request(html);
    input.search_text = "abcd".into();
    input.audio_text = "cdef".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(chapter.text, "😀ab\ncd\nef gh");
    assert!(chapter.search_matches.is_empty());
    assert!(chapter.audio_match.is_none());
    let mut input = request(html);
    input.search_text = "cd\nef".into();
    let chapter = render_chapter(input).unwrap();
    assert_eq!(
        (
            chapter.search_matches[0].start,
            chapter.search_matches[0].end
        ),
        (5, 10)
    );
    let output = joined(&chapter);
    assert!(output.contains("<p>😀ab</p>"));
    assert!(output.contains("cd</mark><br><mark data-reader-search=\"0\">ef</mark>"));
    assert!(!output.contains('\n'));
    assert_eq!(render("<p>pre<em>fix</em></p>").text, "prefix");
}

#[test]
fn an_audio_sentence_narrows_the_segment_match_without_jumping_to_a_repeat() {
    let mut input: ChapterRequest = serde_json::from_value(serde_json::json!({
        "version": 1, "html": "<p>Sim. 😀 Outra. Sim.</p>",
        // Scalar offsets inside the audio text as sent, leading space included.
        "audioText": " 😀 Outra. Sim.", "audioSentence": [10, 14]
    }))
    .unwrap();
    let chapter = render_chapter(input).unwrap();
    let audio = chapter.audio_match.unwrap();
    assert_eq!((audio.start, audio.end), (15, 19));
    // A range outside the segment keeps the whole segment.
    input = serde_json::from_value(serde_json::json!({
        "version": 1, "html": "<p>Um. Dois.</p>", "audioText": "Um. Dois.", "audioSentence": [4, 40]
    }))
    .unwrap();
    let audio = render_chapter(input).unwrap().audio_match.unwrap();
    assert_eq!((audio.start, audio.end), (0, 9));
}

#[test]
fn spoken_segments_that_cross_blocks_are_highlighted() {
    // The narration joins blocks with one space; the reader axis separates them with newlines.
    let source = include_str!("fixtures/narration_chapter.xhtml");
    let spoken = source
        .replace("</h1><p>", " ")
        .replace("</p><p>", " ")
        .replace(
            "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h1>",
            "",
        )
        .replace("</p></body></html>", "");
    let mut at = 0;
    // The four segments of the headed browser proof that got no highlight.
    for length in [174, 750, 768, 766] {
        let segment: String = spoken.chars().skip(at).take(length).collect();
        at += length + 1;
        let mut input = request(source);
        input.audio_text = segment.clone();
        let chapter = render_chapter(input).unwrap();
        let found = chapter
            .audio_match
            .unwrap_or_else(|| panic!("no highlight for the {length} character segment"));
        let units: Vec<u16> = chapter.text.encode_utf16().collect();
        let marked = String::from_utf16(&units[found.start..found.end]).unwrap();
        assert!(marked.contains('\n'), "segment must cross a block");
        let words = |text: &str| text.split_whitespace().collect::<Vec<_>>().join(" ");
        assert_eq!(words(&marked), segment);
    }
}

#[test]
fn a_sentence_inside_a_crossing_segment_keeps_source_offsets() {
    let mut input = request("<h1>😀 Um</h1>\n  <p>Dois\u{a0} três.</p><p>Quatro.</p>");
    // `[start, end)` are scalars of the spoken segment.
    input.audio_text = " 😀 Um Dois três. Quatro.".into();
    input.audio_sentence = Some([6, 17]);
    let chapter = render_chapter(input).unwrap();
    let found = chapter.audio_match.expect("sentence highlight");
    let units: Vec<u16> = chapter.text.encode_utf16().collect();
    assert_eq!(
        String::from_utf16(&units[found.start..found.end]).unwrap(),
        "Dois\u{a0} três."
    );
}

#[test]
fn user_highlights_are_marked_by_index_on_the_text_axis() {
    let mut input = request("<p>Alpha beta gamma</p><p>Delta epsilon</p>");
    let units: Vec<u16> = render_chapter(request("<p>Alpha beta gamma</p><p>Delta epsilon</p>"))
        .unwrap()
        .text
        .encode_utf16()
        .collect();
    let find = |needle: &str| {
        let hay = String::from_utf16(&units).unwrap();
        let byte = hay.find(needle).unwrap();
        let start = hay[..byte].encode_utf16().count();
        [start, start + needle.encode_utf16().count()]
    };
    input.highlights = vec![find("beta"), find("epsilon")];
    let html = render_chapter(input).unwrap().pages[0].html.clone();
    assert!(
        html.contains("<mark data-reader-highlight=\"0\">beta</mark>"),
        "{html}"
    );
    assert!(
        html.contains("<mark data-reader-highlight=\"1\">epsilon</mark>"),
        "{html}"
    );
    assert!(
        !html.contains("<mark data-reader-highlight=\"0\">Alpha"),
        "{html}"
    );
}

#[test]
fn audio_pages_json_returns_only_the_pages_the_narration_paints() {
    let html = format!(
        "<p>First block.</p>{}<p>Narrated here.</p>",
        "<p>filler text</p>".repeat(400)
    );
    let request = serde_json::json!({"version": 1, "html": html, "audioText": "Narrated here."});
    let full = render_chapter(serde_json::from_value(request.clone()).unwrap()).unwrap();
    assert!(full.pages.len() > 1);
    let found: serde_json::Value =
        serde_json::from_str(&crate::reader::audio_pages_json(&request.to_string()).unwrap())
            .unwrap();
    let pages = found["pages"].as_array().unwrap();
    assert_eq!(pages.len(), 1);
    assert_eq!(pages[0]["index"], found["audioMatch"]["pageIndex"]);
    assert!(pages[0]["html"]
        .as_str()
        .unwrap()
        .contains("data-reader-audio"));
    let none = serde_json::json!({"version": 1, "html": "<p>x</p>", "audioText": "absent words"});
    let found: serde_json::Value =
        serde_json::from_str(&crate::reader::audio_pages_json(&none.to_string()).unwrap()).unwrap();
    assert!(found["audioMatch"].is_null() && found["pages"].as_array().unwrap().is_empty());
}

/// Review follow-up of #2423: a narration update keeps the chapter layout, so Rust must not
/// parse and paginate the whole chapter again for every sentence.
#[test]
fn audio_pages_json_lays_out_a_chapter_once_across_narration_updates() {
    let html: String = (0..120)
        .map(|index| format!("<p>Sentence number {index} of the chapter. A clause follows it.</p>"))
        .collect();
    let request = |audio: &str, font_scale: f64| {
        serde_json::json!({
            "version": 1, "html": html, "audioText": audio, "searchText": "clause",
            "highlights": [[40, 90]],
            "preferences": {"fontScale": font_scale, "lineHeight": 1.75, "widthRem": 48.0},
        })
    };
    let layouts = || crate::reader::CHAPTER_LAYOUTS.with(|count| count.get());
    let audio_pages = |value: &serde_json::Value| -> serde_json::Value {
        serde_json::from_str(&crate::reader::audio_pages_json(&value.to_string()).unwrap()).unwrap()
    };
    let sentences = [3, 57, 118, 57, 4];
    let before = layouts();
    let followed: Vec<_> = sentences
        .iter()
        .map(|index| {
            audio_pages(&request(
                &format!("Sentence number {index} of the chapter."),
                1.05,
            ))
        })
        .collect();
    assert_eq!(
        layouts() - before,
        1,
        "{} layouts for {} narration updates of one chapter",
        layouts() - before,
        sentences.len()
    );

    // The pages are the ones a full render paints, byte for byte.
    for (index, found) in sentences.iter().zip(&followed) {
        let full = render_chapter(
            serde_json::from_value(request(
                &format!("Sentence number {index} of the chapter."),
                1.05,
            ))
            .unwrap(),
        )
        .unwrap();
        let expected = full.audio_match.as_ref().unwrap();
        assert_eq!(found["audioMatch"], serde_json::to_value(expected).unwrap());
        let pages = found["pages"].as_array().unwrap();
        assert!(!pages.is_empty());
        for page in pages {
            let painted = &full.pages[page["index"].as_u64().unwrap() as usize];
            assert_eq!(page["html"], painted.html.as_str());
            assert_eq!(page["start"], painted.start);
            assert_eq!(page["end"], painted.end);
        }
    }

    // Another layout input (typography here) lays the chapter out again.
    let before = layouts();
    audio_pages(&request("Sentence number 3 of the chapter.", 1.3));
    assert_eq!(layouts() - before, 1);
}
