//! Note references, same-document note bodies and link anchors on the normalized text axis.
use super::blocks::project_raw;
use super::markup::attribute;

/// A same-document link is a note reference when it targets a fragment whose name or
/// `epub:type` says note (mirrors `epub_footnotes`, which resolves the same links).
pub(super) fn note_fragment(event: &quick_xml::events::BytesStart<'_>) -> Option<(String, bool)> {
    let href = attribute(event, b"href")?;
    let (path, fragment) = href.trim().split_once('#')?;
    if fragment.is_empty() {
        return None;
    }
    let fragment = percent_encoding::percent_decode_str(fragment)
        .decode_utf8_lossy()
        .into_owned();
    crate::epub::epub_footnotes::is_note_link(
        &href,
        attribute(event, b"type").as_deref(),
        attribute(event, b"role").as_deref(),
    )
    .then(|| (fragment, path.is_empty()))
}

/// A footnote reference found in the chapter text.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NoteRef {
    /// Scalar offset right after the reference label on the normalized text axis.
    pub end: usize,
    /// Fragment id the reference links to.
    pub target: String,
    /// Scalar range of the note body when it lives inside this same document.
    pub body: Option<std::ops::Range<usize>>,
}

/// Where note references and same-document note bodies sit on the normalized text axis
/// returned by `html_to_text_projection` (the axis itself is unchanged).
pub(in crate::epub) fn note_positions(html: &str) -> Vec<NoteRef> {
    let raw = project_raw(html);
    if raw.ref_marks.is_empty() {
        return Vec::new();
    }
    // Token table: (raw start, scalar start, raw end) of the normalized words.
    let mut tokens = Vec::new();
    let mut cursor = 0;
    let mut scalars = 0;
    for token in raw.out.split_whitespace() {
        let start = cursor + raw.out[cursor..].find(token).expect("source token");
        if scalars > 0 {
            scalars += 1;
        }
        let width = token.chars().count();
        tokens.push((start, scalars, start + token.len()));
        scalars += width;
        cursor = start + token.len();
    }
    let first_at_or_after = |mark: usize| {
        tokens
            .iter()
            .find(|token| token.0 >= mark)
            .map_or(scalars, |token| token.1)
    };
    let last_before = |mark: usize| {
        tokens
            .iter()
            .rev()
            .find(|token| token.0 < mark)
            .map_or(0, |token| {
                token.1
                    + raw.out[token.0..mark.min(token.2)]
                        .trim_end()
                        .chars()
                        .count()
            })
    };
    let mut refs = Vec::new();
    for (_, end, fragment, same_document) in &raw.ref_marks {
        let end_scalar = last_before(*end);
        if end_scalar == 0 {
            continue;
        }
        let body = same_document
            .then(|| raw.id_ranges.get(fragment))
            .flatten()
            .map(|(body_start, body_end)| first_at_or_after(*body_start)..last_before(*body_end))
            .filter(|range| range.start < range.end);
        refs.push(NoteRef {
            end: end_scalar,
            target: fragment.clone(),
            body,
        });
    }
    refs
}

/// Most ids kept per chapter besides the wanted ones, so a book with an id on every element
/// cannot inflate the chapter metadata.
const MAX_LINK_TARGETS: usize = 2000;

/// Scalar offsets (normalized text axis) of the wanted fragment ids and of the other element
/// ids a link may point at (up to `MAX_LINK_TARGETS`, first in document order), in document order.
pub(in crate::epub) fn anchor_positions(
    html: &str,
    wanted: &std::collections::HashSet<String>,
) -> Vec<(String, usize)> {
    let raw = project_raw(html);
    let mut others: Vec<(usize, &String)> = raw
        .id_ranges
        .iter()
        .filter(|(id, _)| !wanted.contains(*id))
        .map(|(id, (start, _))| (*start, id))
        .collect();
    others.sort();
    let extra: std::collections::HashSet<&String> = others
        .into_iter()
        .take(MAX_LINK_TARGETS)
        .map(|(_, id)| id)
        .collect();
    let mut found: Vec<(usize, &String)> = raw
        .id_ranges
        .iter()
        .filter(|(id, _)| wanted.contains(*id) || extra.contains(id))
        .map(|(id, (start, _))| (*start, id))
        .collect();
    found.sort();
    // Scalar offset of the first normalized word at or after each raw start.
    let mut cursor = 0;
    let mut scalars = 0;
    let mut tokens = Vec::new();
    for token in raw.out.split_whitespace() {
        let start = cursor + raw.out[cursor..].find(token).expect("source token");
        if scalars > 0 {
            scalars += 1;
        }
        tokens.push((start, scalars));
        scalars += token.chars().count();
        cursor = start + token.len();
    }
    found
        .into_iter()
        .map(|(start, id)| {
            let offset = tokens
                .iter()
                .find(|token| token.0 >= start)
                .map_or(scalars, |token| token.1);
            (id.clone(), offset)
        })
        .collect()
}
