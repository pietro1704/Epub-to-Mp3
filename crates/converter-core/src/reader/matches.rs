//! Matching uses one canonical text axis and never slices within a surrogate.
use super::{bounded, Result, MAX_MATCHES};

#[derive(Debug, Clone)]
pub(super) struct TextRange {
    pub start: usize,
    pub end: usize,
}

pub(super) fn search(text: &str, query: &str) -> Result<Vec<TextRange>> {
    let query: String = query.trim().chars().flat_map(char::to_lowercase).collect();
    if query.is_empty() {
        return Ok(Vec::new());
    }
    let mut folded = String::new();
    let mut boundaries = Vec::new();
    let mut offset = 0;
    for character in text.chars() {
        boundaries.push((folded.len(), offset));
        folded.extend(character.to_lowercase());
        offset += character.len_utf16();
    }
    boundaries.push((folded.len(), offset));
    let boundary = |byte| {
        boundaries
            .binary_search_by_key(&byte, |(position, _)| *position)
            .ok()
            .map(|index| boundaries[index].1)
    };
    let mut ranges = Vec::new();
    for (byte, matched) in folded.match_indices(&query) {
        // A partial case-fold expansion is not a complete source character.
        if let (Some(start), Some(end)) = (boundary(byte), boundary(byte + matched.len())) {
            ranges.push(TextRange { start, end });
            bounded(ranges.len(), MAX_MATCHES, "search matches")?;
        }
    }
    Ok(ranges)
}

pub(super) fn audio(
    text: &str,
    skip: &[(usize, usize)],
    sent: &str,
    sentence: Option<[usize; 2]>,
) -> Option<TextRange> {
    let query = sent.trim();
    if query.is_empty() {
        return None;
    }
    // The narration joins blocks with a space where the reader axis has newlines.
    let (folded, spans) = collapse(text, skip);
    let byte = folded.find(&collapse(query, &[]).0)?;
    // The segment locates the place; the sentence only narrows it, so a repeated one cannot move it.
    let part = sentence
        .and_then(|range| narrowed(sent, query, range))
        .unwrap_or(query);
    let skipped = part.as_ptr() as usize - query.as_ptr() as usize;
    let first = folded[..byte].chars().count() + collapse(&query[..skipped], &[]).1.len();
    let last = first + collapse(part, &[]).1.len() - 1;
    Some(TextRange {
        start: spans.get(first)?.0,
        end: spans.get(last)?.1,
    })
}

/// `text` without the `skip` ranges and with every whitespace run as one space, plus
/// the UTF-16 range behind each character.
fn collapse(text: &str, skip: &[(usize, usize)]) -> (String, Vec<(usize, usize)>) {
    let mut folded = String::with_capacity(text.len());
    let mut spans: Vec<(usize, usize)> = Vec::new();
    let mut offset = 0;
    let mut spacing = false;
    for character in text.chars() {
        let end = offset + character.len_utf16();
        if skip.iter().any(|(from, to)| (*from..*to).contains(&offset)) {
            offset = end;
            continue;
        }
        let space = character.is_whitespace();
        match spans.last_mut() {
            Some(span) if space && spacing => span.1 = end,
            _ => {
                folded.push(if space { ' ' } else { character });
                spans.push((offset, end));
            }
        }
        spacing = space;
        offset = end;
    }
    (folded, spans)
}

/// The trimmed `[start, end)` scalars of `sent`, as a slice of its trimmed `query`.
fn narrowed<'a>(sent: &str, query: &'a str, [start, end]: [usize; 2]) -> Option<&'a str> {
    if start >= end || end > sent.chars().count() {
        return None;
    }
    let lead = sent.chars().take_while(|c| c.is_whitespace()).count();
    let byte = |scalar: usize| {
        query
            .char_indices()
            .nth(scalar.saturating_sub(lead))
            .map_or(query.len(), |(byte, _)| byte)
    };
    let part = query[byte(start)..byte(end)].trim();
    (!part.is_empty()).then_some(part)
}
