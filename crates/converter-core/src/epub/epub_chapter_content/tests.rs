use super::notes::NoteRef;
use super::toc_titles::toc_title_for;
use super::*;
use crate::toc::TocItem;

#[cfg(test)]
mod paragraph_tests {
    use super::*;

    #[test]
    fn paragraph_metadata_preserves_canonical_text_and_unicode_axis() {
        let html = "<html><head><title>Ignore</title><style>hidden</style></head><body><h1>Título</h1><p>Água <em>clara</em> e fresca.</p><p>Segunda frase.</p><script>hidden</script></body></html>";
        let (text, ends, _) = html_to_text_projection(html);
        assert_eq!(text, "Título Água clara e fresca. Segunda frase.");
        assert_eq!(ends, vec![6, 27, 42]);
        assert!(ends.iter().all(|end| *end <= text.chars().count()));
    }

    #[test]
    fn nested_empty_blocks_inline_markup_and_missing_metadata_are_compatible() {
        for (html, expected) in [
            (
                "<div><p>One <b>bold</b> word.</p><p></p><p>Next.</p></div>",
                "One bold word. Next.",
            ),
            ("plain   text", "plain text"),
            ("<p>   </p>", ""),
            ("<ul><li>First</li><li>Second</li></ul>", "First Second"),
        ] {
            let (text, ends, _) = html_to_text_projection(html);
            assert_eq!(text, expected);
            assert!(ends.windows(2).all(|pair| pair[0] < pair[1]));
            assert!(ends
                .iter()
                .all(|end| *end > 0 && *end <= text.chars().count()));
        }
        assert!(html_to_text_projection("plain text").1.is_empty());
    }
}

#[cfg(test)]
mod heading_tests {
    use super::*;

    #[test]
    fn headings_preserve_plain_text_and_only_mark_structural_titles() {
        let (text, _, ends) = html_to_text_projection("<head><title>Hidden</title></head><x:H1>Água <em>clara</em></x:H1><p>A body title is ordinary prose.</p><h2>Fim</h2><p>Final.</p>");
        assert_eq!(
            text,
            "Água clara A body title is ordinary prose. Fim Final."
        );
        assert_eq!(
            ends,
            [
                "Água clara".chars().count(),
                "Água clara A body title is ordinary prose. Fim"
                    .chars()
                    .count()
            ]
        );
    }

    #[test]
    fn final_heading_is_marked_without_marking_a_later_body_end() {
        assert_eq!(html_to_text_projection("<h1>Title</h1><p>Body</p>").2, [5]);
        assert_eq!(html_to_text_projection("<p>Body</p><h6>Title</h6>").2, [10]);
        assert!(html_to_text_projection("<p>Only body</p><h1> </h1>")
            .2
            .is_empty());
    }
}

#[cfg(test)]
mod note_position_tests {
    use super::*;

    #[test]
    fn a_file_shared_by_a_numeric_label_and_a_real_title_takes_the_title() {
        let item = |title: &str, href: &str, children: Vec<TocItem>| TocItem {
            title: title.into(),
            href: href.into(),
            level: 1,
            children,
        };
        let toc = vec![
            item(
                "5",
                "c5.xhtml",
                vec![item("Entidades", "c5.xhtml#s", vec![])],
            ),
            item("VI", "c6.xhtml", vec![]),
            item(
                "A",
                "ca.xhtml",
                vec![item("Apendice", "ca.xhtml#s", vec![])],
            ),
        ];
        assert_eq!(
            toc_title_for(&toc, "c5.xhtml").as_deref(),
            Some("Entidades")
        );
        assert_eq!(toc_title_for(&toc, "ca.xhtml").as_deref(), Some("Apendice"));
        // Nothing better is available, so the label stays.
        assert_eq!(toc_title_for(&toc, "c6.xhtml").as_deref(), Some("VI"));
    }

    fn node(title: &str, href: &str, children: Vec<TocItem>) -> TocItem {
        TocItem {
            title: title.into(),
            href: href.into(),
            level: 1,
            children,
        }
    }

    #[test]
    fn duplicate_numeric_titles_take_the_parent_title_as_prefix() {
        let toc = vec![
            node(
                "Parte I",
                "p1.xhtml",
                vec![node("1", "a.xhtml", vec![]), node("2", "b.xhtml", vec![])],
            ),
            node(
                "Parte II",
                "p2.xhtml",
                vec![
                    node("1", "c.xhtml", vec![]),
                    node("Final", "d.xhtml", vec![]),
                ],
            ),
            node("7", "e.xhtml", vec![]),
        ];
        let name = |key| toc_qualified_title(&toc, key).unwrap();
        assert_eq!(name("a.xhtml"), "Parte I - 1");
        assert_eq!(name("c.xhtml"), "Parte II - 1");
        // Unique labels, real titles and root entries stay as they are.
        assert_eq!(name("b.xhtml"), "2");
        assert_eq!(name("d.xhtml"), "Final");
        assert_eq!(name("e.xhtml"), "7");
    }

    #[test]
    fn a_level_jump_keeps_the_nesting_depth() {
        let mut levels = [1, 4, 4, 2, 6, 1];
        compact_levels(&mut levels);
        assert_eq!(levels, [1, 2, 2, 2, 3, 1]);
    }

    #[test]
    fn anchor_positions_cover_empty_and_wrapping_id_elements() {
        let html = r#"<body><p>Alpha beta</p><a id="mark"/><p>Gamma <span id="in">delta</span></p><h2 id="h">Head</h2><p id="other">x</p></body>"#;
        let wanted = ["mark", "in", "h", "missing"]
            .iter()
            .map(|s| s.to_string())
            .collect();
        assert_eq!(
            anchor_positions(html, &wanted),
            [
                ("mark".into(), 11),
                ("in".into(), 17),
                ("h".into(), 23),
                ("other".into(), 28)
            ]
        );
    }

    #[test]
    fn note_references_and_same_document_bodies_are_positioned_on_the_text_axis() {
        let html = "<p>Texto antes<a href=\"#n1\" epub:type=\"noteref\">1</a> e depois.</p><aside id=\"n1\" epub:type=\"footnote\"><p>Corpo da nota.</p></aside>";
        let (text, _, _) = html_to_text_projection(html);
        assert_eq!(text, "Texto antes 1 e depois. Corpo da nota.");
        let notes = note_positions(html);
        let after_label = "Texto antes 1".chars().count();
        let body_start = "Texto antes 1 e depois. ".chars().count();
        assert_eq!(
            notes,
            vec![NoteRef {
                end: after_label,
                target: "n1".into(),
                body: Some(body_start..text.chars().count()),
            }]
        );
    }

    #[test]
    fn a_reference_to_another_document_has_no_body_in_this_chapter() {
        let notes = note_positions(
            "<p>Texto<a href=\"notes.xhtml#n1\">1</a>.</p><p id=\"n1\">Mesmo id.</p>",
        );
        assert_eq!(notes.len(), 1);
        assert_eq!(notes[0].target, "n1");
        assert_eq!(notes[0].body, None);
    }

    #[test]
    fn ordinary_links_are_not_notes() {
        let notes = note_positions(
            "<p>Veja <a href=\"cap2.xhtml\">aqui</a> e <a href=\"#topo\">topo</a>.</p>",
        );
        assert!(notes.is_empty());
    }
}

#[cfg(test)]
mod text_node_tests {
    use super::*;

    #[test]
    fn predefined_and_numeric_references_are_resolved() {
        let html = "<h1>Tom &amp; Jerry</h1><p>if (a &lt; b &amp;&amp; b &gt; c) &quot;ok&quot; d&apos;&#193;gua &#x2014; fim&nbsp;aqui</p>";
        assert_eq!(
            html_to_text_projection(html).0,
            "Tom & Jerry if (a < b && b > c) \"ok\" d'Água — fim aqui"
        );
        assert_eq!(first_heading(html).as_deref(), Some("Tom & Jerry"));
    }

    #[test]
    fn an_unknown_named_reference_never_joins_words() {
        assert_eq!(html_to_text_projection("<p>um&bogus;dois</p>").0, "um dois");
    }

    #[test]
    fn inline_markup_never_splits_words() {
        let html = "<p><span class=\"dropcap\">N</span>ADA do <em>Fluminense</em>, nem<!-- c --> isso.</p>";
        assert_eq!(
            html_to_text_projection(html).0,
            "NADA do Fluminense, nem isso."
        );
    }

    #[test]
    fn block_and_break_boundaries_still_separate_words() {
        let html = "<body><div>um</div><p>dois<br/>três<br />quatro<hr/>cinco</p><table><caption>seis</caption><tr><td>sete</td><td>oito</td></tr></table><figure><img src=\"a\"/><figcaption>nove</figcaption>dez</figure></body>";
        assert_eq!(
            html_to_text_projection(html).0,
            "um dois três quatro cinco seis sete oito nove dez"
        );
    }

    #[test]
    fn note_labels_never_glue_to_the_previous_word() {
        let html = "<p>Smithfield<sup>1</sup>, fim.<a href=\"n.xhtml#note2\">2</a> Outro<sup><a href=\"#fn3\">[3]</a></sup> e o 1<sup>o</sup> dia de N<span>ADA</span> [<sup>4</sup>].</p>";
        assert_eq!(
            html_to_text_projection(html).0,
            "Smithfield 1, fim. 2 Outro [3] e o 1o dia de NADA [4]."
        );
    }

    #[test]
    fn a_glued_note_reference_ends_at_its_label() {
        let html = "<p>Texto<a href=\"notes.xhtml#n1\">1</a>. Depois.</p>";
        assert_eq!(html_to_text_projection(html).0, "Texto 1. Depois.");
        assert_eq!(note_positions(html)[0].end, "Texto 1".chars().count());
    }
}

#[cfg(test)]
mod language_span_tests {
    use super::*;
    use crate::language::LanguageSpan;

    fn spans(html: &str) -> (String, Vec<(String, String)>) {
        let (text, _, _) = html_to_text_projection(html);
        let found = html_language_spans(html)
            .into_iter()
            .map(|span: LanguageSpan| {
                let words: String = text
                    .chars()
                    .skip(span.start)
                    .take(span.end - span.start)
                    .collect();
                (words, span.language)
            })
            .collect();
        (text, found)
    }

    #[test]
    fn an_inline_lang_attribute_marks_its_words_on_the_text_axis() {
        let (_, found) = spans(
            "<html lang=\"pt-BR\"><body><p>Ele disse <span lang=\"en\">good morning</span> e saiu.</p></body></html>",
        );
        assert_eq!(found, [("good morning".to_string(), "en".to_string())]);
    }

    #[test]
    fn xml_lang_a_whole_block_and_nesting_are_reported_outer_first() {
        let (_, found) = spans(
            "<body xml:lang=\"pt\"><blockquote xml:lang=\"fr\"><p>Bonjour le monde, <i lang=\"la\">veni vidi</i> fin.</p></blockquote><p>Resto.</p></body>",
        );
        assert_eq!(
            found,
            [
                (
                    "Bonjour le monde, veni vidi fin.".to_string(),
                    "fr".to_string()
                ),
                ("veni vidi".to_string(), "la".to_string())
            ]
        );
    }

    #[test]
    fn the_document_language_and_empty_or_invalid_values_are_not_spans() {
        let (_, found) = spans(
            "<html lang=\"pt\"><body lang=\"pt\"><p lang=\"\">um</p><p lang=\"not a tag!\">dois</p></body></html>",
        );
        assert!(found.is_empty(), "{found:?}");
    }
}
