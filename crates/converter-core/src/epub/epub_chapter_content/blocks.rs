//! Block extraction: the normalized text axis with its paragraph and heading ends.
use super::markup::{
    attribute, is_block_element, is_heading, is_note_label, is_word_separator, push_reference,
};
use super::notes::note_fragment;
use crate::epub::epub_package::local_name;
use quick_xml::events::Event;
use quick_xml::Reader;
use std::collections::HashMap;

/// Raw (unnormalized) projection plus the marks the note positions are derived from.
pub(super) struct RawProjection {
    pub(super) out: String,
    pub(super) paragraph_boundaries: Vec<usize>,
    pub(super) heading_boundaries: Vec<usize>,
    /// (raw start of the link, raw end of the link, fragment) for note-like links.
    pub(super) ref_marks: Vec<(usize, usize, String, bool)>,
    /// Raw (start, end) of every element that carries an `id`.
    pub(super) id_ranges: HashMap<String, (usize, usize)>,
    /// Raw (start, end, language) of every element below `<body>` that declares a valid
    /// `lang`/`xml:lang`, in closing order (inner before outer).
    pub(super) lang_ranges: Vec<(usize, usize, String)>,
}

pub(super) fn project_raw(html: &str) -> RawProjection {
    let ordered = crate::parallel_columns::reading_order(html);
    let mut reader = Reader::from_str(&ordered);
    let mut skip_depth = 0usize;
    let mut out = String::new();
    let mut paragraph_boundaries = Vec::new();
    let mut heading_boundaries = Vec::new();
    let mut heading_start = None;
    let mut ref_marks = Vec::new();
    let mut id_ranges = HashMap::new();
    let mut lang_ranges = Vec::new();
    // Parallel to `open`: the language the element declares and its raw start.
    let mut open_lang: Vec<Option<(usize, String)>> = Vec::new();
    // A superscript or note link just opened: its first text may be a note label.
    let mut label_opened = false;
    // Open elements outside skipped subtrees: (id, raw start) and the open link, if any.
    let mut open: Vec<Option<(String, usize)>> = Vec::new();
    // Parallel to `open`: (raw start, is a paragraph-level element).
    let mut open_meta: Vec<(usize, bool)> = Vec::new();
    // Number links that open their paragraph (`<p><a id="n">2</a> Body</p>`): the id names the
    // whole paragraph, resolved when it closes. (id, depth of the paragraph in `open`).
    let mut paragraph_ids: Vec<(String, usize)> = Vec::new();
    let mut open_ref: Option<(usize, (String, bool), usize)> = None;
    loop {
        match reader.read_event() {
            Ok(Event::Start(event)) => {
                let name = event.name().as_ref().to_vec();
                let name = local_name(&name);
                if skip_depth > 0 {
                    skip_depth += 1;
                } else if matches!(name, b"head" | b"script" | b"style" | b"title") {
                    skip_depth = 1;
                } else {
                    let start = out.len();
                    open.push(attribute(&event, b"id").map(|id| (id, start)));
                    open_meta.push((start, is_block_element(name)));
                    // The document's own language (html/body) is the book's, not a span.
                    open_lang.push(
                        (!matches!(name, b"html" | b"body"))
                            .then(|| attribute(&event, b"lang"))
                            .flatten()
                            .map(|value| value.trim().replace('_', "-"))
                            .filter(|value| crate::language::valid_tag(value))
                            .map(|value| (start, value)),
                    );
                    if name == b"a" && open_ref.is_none() {
                        if let Some(fragment) = note_fragment(&event) {
                            open_ref = Some((start, fragment, open.len()));
                        }
                    }
                    label_opened |=
                        name == b"sup" || (name == b"a" && note_fragment(&event).is_some());
                    if is_word_separator(name) {
                        out.push(' ');
                    }
                    if is_block_element(name) || is_heading(name) {
                        paragraph_boundaries.push(out.len());
                        out.push(' ');
                        if is_heading(name) {
                            heading_start = Some(out.len());
                        }
                    }
                }
            }
            Ok(Event::End(event)) => {
                label_opened = false;
                let name = event.name().as_ref().to_vec();
                let name = local_name(&name);
                if skip_depth > 0 {
                    skip_depth -= 1;
                } else {
                    let meta = open_meta.pop();
                    if let Some(Some((start, language))) = open_lang.pop() {
                        lang_ranges.push((start, out.len(), language));
                    }
                    let closing_depth = open.len();
                    if let Some(Some((id, start))) = open.pop() {
                        let first = !id_ranges.contains_key(&id);
                        let range = (start, out.len());
                        id_ranges.entry(id.clone()).or_insert(range);
                        let opens_paragraph = first
                            && name == b"a"
                            && is_note_label(&out[start..])
                            && open_meta.last().is_some_and(|(parent_start, block)| {
                                *block && out[*parent_start..start].trim().is_empty()
                            });
                        if opens_paragraph {
                            paragraph_ids.push((id, closing_depth - 1));
                        }
                    }
                    if let Some((paragraph_start, _)) = meta {
                        while let Some((id, _)) = paragraph_ids
                            .iter()
                            .position(|(_, depth)| *depth == closing_depth)
                            .map(|at| paragraph_ids.remove(at))
                        {
                            id_ranges.insert(id, (paragraph_start, out.len()));
                        }
                    }
                    if open_ref
                        .as_ref()
                        .is_some_and(|(_, _, depth)| *depth == open.len() + 1)
                    {
                        let (start, (fragment, same_document), _) =
                            open_ref.take().expect("open note reference");
                        ref_marks.push((start, out.len(), fragment, same_document));
                    }
                    if is_block_element(name) || is_heading(name) {
                        if is_heading(name) {
                            if heading_start
                                .take()
                                .is_some_and(|start| !out[start..].trim().is_empty())
                            {
                                heading_boundaries.push(out.len());
                            }
                        }
                        paragraph_boundaries.push(out.len());
                        out.push(' ');
                    }
                    if is_word_separator(name) {
                        out.push(' ');
                    }
                }
            }
            Ok(Event::Empty(event)) if skip_depth == 0 => {
                let name = event.name();
                let name = local_name(name.as_ref());
                if let Some(id) = attribute(&event, b"id") {
                    id_ranges.entry(id).or_insert((out.len(), out.len()));
                }
                if is_block_element(name) {
                    paragraph_boundaries.push(out.len());
                    out.push(' ');
                } else if is_word_separator(name) {
                    out.push(' ');
                }
            }
            Ok(Event::Text(event)) if skip_depth == 0 => {
                let text = String::from_utf8_lossy(event.as_ref());
                if std::mem::take(&mut label_opened)
                    && is_note_label(&text)
                    && out
                        .chars()
                        .last()
                        .is_some_and(|c| !c.is_whitespace() && !"([".contains(c))
                {
                    out.push(' ');
                }
                out.push_str(&text);
            }
            Ok(Event::CData(event)) if skip_depth == 0 => {
                out.push_str(&String::from_utf8_lossy(event.as_ref()));
            }
            Ok(Event::GeneralRef(event)) if skip_depth == 0 => push_reference(&mut out, &event),
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    RawProjection {
        out,
        paragraph_boundaries,
        heading_boundaries,
        ref_marks,
        id_ranges,
        lang_ranges,
    }
}

/// The languages the markup declares for ranges of the normalized chapter text, outer first,
/// on the same Unicode-scalar axis as `html_to_text_projection`.
pub(crate) fn html_language_spans(html: &str) -> Vec<crate::language::LanguageSpan> {
    let raw = project_raw(html);
    if raw.lang_ranges.is_empty() {
        return Vec::new();
    }
    // (raw start, scalar start, scalar end) of each token of the normalized text.
    let mut tokens = Vec::new();
    let (mut cursor, mut scalars) = (0, 0);
    for token in raw.out.split_whitespace() {
        let start = cursor + raw.out[cursor..].find(token).expect("source token");
        if !tokens.is_empty() {
            scalars += 1;
        }
        let first = scalars;
        scalars += token.chars().count();
        tokens.push((start, first, scalars));
        cursor = start + token.len();
    }
    let mut spans = raw
        .lang_ranges
        .iter()
        .filter_map(|(from, to, language)| {
            let first = tokens.iter().find(|token| token.0 >= *from)?;
            let last = tokens.iter().rev().find(|token| token.0 < *to)?;
            (first.1 < last.2).then(|| crate::language::LanguageSpan {
                start: first.1,
                end: last.2,
                language: language.clone(),
            })
        })
        .collect::<Vec<_>>();
    spans.sort_by_key(|span| (span.start, std::cmp::Reverse(span.end)));
    spans
}

pub(crate) fn html_to_text_projection(html: &str) -> (String, Vec<usize>, Vec<usize>) {
    let raw = project_raw(html);
    normalize_with_paragraph_ends(&raw.out, &raw.paragraph_boundaries, &raw.heading_boundaries)
}

/// The class of the innermost block around each run of text, one entry per block, in order.
pub(in crate::epub) fn block_classes(html: &str) -> Vec<Option<String>> {
    let mut reader = Reader::from_str(html);
    reader.config_mut().check_end_names = false;
    // Open blocks: (class, already listed).
    let mut open: Vec<(Option<String>, bool)> = Vec::new();
    let mut classes = Vec::new();
    loop {
        match reader.read_event() {
            Ok(Event::Start(event)) => {
                let name = event.name();
                let name = local_name(name.as_ref());
                if is_block_element(name) || is_heading(name) {
                    open.push((attribute(&event, b"class"), false));
                }
            }
            Ok(Event::End(event)) => {
                let name = event.name();
                let name = local_name(name.as_ref());
                if is_block_element(name) || is_heading(name) {
                    open.pop();
                }
            }
            Ok(Event::Text(event)) => {
                let blank = String::from_utf8_lossy(event.as_ref()).trim().is_empty();
                if let Some((class, listed)) = open.last_mut() {
                    if !blank && !std::mem::replace(listed, true) {
                        classes.push(class.clone());
                    }
                }
            }
            Ok(Event::Eof) | Err(_) => return classes,
            _ => {}
        }
    }
}

/// Project block ends onto the existing normalized Unicode-scalar text axis.
fn normalize_with_paragraph_ends(
    raw: &str,
    boundaries: &[usize],
    headings: &[usize],
) -> (String, Vec<usize>, Vec<usize>) {
    let mut normalized = String::new();
    let mut paragraph_ends = Vec::new();
    let mut heading_ends = Vec::new();
    let mut heading = 0;
    let mut boundary = 0;
    let mut raw_cursor = 0;
    let mut scalars = 0;
    for token in raw.split_whitespace() {
        let start = raw_cursor + raw[raw_cursor..].find(token).expect("source token");
        while heading < headings.len() && headings[heading] <= start {
            if scalars > 0 && heading_ends.last() != Some(&scalars) {
                heading_ends.push(scalars);
            }
            heading += 1;
        }
        while boundary < boundaries.len() && boundaries[boundary] <= start {
            if scalars > 0 && paragraph_ends.last() != Some(&scalars) {
                paragraph_ends.push(scalars);
            }
            boundary += 1;
        }
        if !normalized.is_empty() {
            normalized.push(' ');
            scalars += 1;
        }
        normalized.push_str(token);
        scalars += token.chars().count();
        raw_cursor = start + token.len();
    }
    if !boundaries.is_empty() && scalars > 0 && paragraph_ends.last() != Some(&scalars) {
        paragraph_ends.push(scalars);
    }
    if heading < headings.len() && scalars > 0 && heading_ends.last() != Some(&scalars) {
        heading_ends.push(scalars);
    }
    (normalized, paragraph_ends, heading_ends)
}
