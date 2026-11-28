//! Contents from chapter headings for books whose navigation does not divide the text.
use super::Chapter;
use crate::toc::TocItem;

/// Splits the only chapter of a book at its headings when the navigation lists at most one
/// entry. Returns the generated contents, or `None` (and leaves `chapters` alone) when the
/// text has fewer than two headings.
pub(super) fn split_at_headings(
    chapters: &mut Vec<Chapter>,
    toc: &[TocItem],
) -> Option<Vec<TocItem>> {
    if chapters.len() != 1 || toc.iter().map(count_items).sum::<usize>() > 1 {
        return None;
    }
    let chapter = &chapters[0];
    let heading_ends = &chapter.heading_ends;
    if heading_ends.len() < 2 {
        return None;
    }
    let chars: Vec<char> = chapter.text.chars().collect();
    // A heading starts where the previous paragraph ended.
    let starts: Vec<usize> = heading_ends
        .iter()
        .map(|end| {
            chapter
                .paragraph_ends
                .iter()
                .copied()
                .filter(|paragraph| paragraph < end)
                .max()
                .unwrap_or(0)
        })
        .collect();
    let mut bounds: Vec<(usize, usize, usize)> = Vec::new(); // (start, end, heading end)
    for (k, start) in starts.iter().enumerate() {
        let next = starts.get(k + 1).copied().unwrap_or(chars.len());
        bounds.push((*start, next, heading_ends[k]));
    }
    let mut pieces = Vec::new();
    let mut items = Vec::new();
    let preamble: String = chars[..starts[0]].iter().collect();
    let original = chapter.clone();
    let mut cursor_index = 1;
    if !preamble.trim().is_empty() {
        let mut piece = slice(&original, 0, starts[0], cursor_index);
        piece.name = original.name.clone();
        pieces.push(piece);
        cursor_index += 1;
    }
    for (start, end, heading_end) in bounds {
        let title: String = chars[start..heading_end]
            .iter()
            .collect::<String>()
            .trim()
            .to_string();
        if title.is_empty() {
            continue;
        }
        let mut piece = slice(&original, start, end, cursor_index);
        piece.name = title.clone();
        items.push(TocItem {
            title,
            href: format!("heading-{cursor_index}"),
            level: 1,
            children: Vec::new(),
        });
        pieces.push(piece);
        cursor_index += 1;
    }
    if items.len() < 2 {
        return None;
    }
    *chapters = pieces;
    Some(items)
}

fn count_items(item: &TocItem) -> usize {
    1 + item.children.iter().map(count_items).sum::<usize>()
}

/// The part of `chapter` between scalar offsets `start..end`, rebased to start at 0.
fn slice(chapter: &Chapter, start: usize, end: usize, index: usize) -> Chapter {
    let text: String = chapter.text.chars().skip(start).take(end - start).collect();
    let lead = text.chars().take_while(|c| c.is_whitespace()).count();
    let text: String = text.trim().to_string();
    let base = start + lead;
    let within =
        |offset: usize| offset > base.saturating_sub(1) && offset <= base + text.chars().count();
    let rebase = |offset: usize| offset - base;
    let note_marks: Vec<_> = chapter
        .note_marks
        .iter()
        .filter(|mark| mark.reference_end > base && within(mark.reference_end))
        .cloned()
        .map(|mut mark| {
            mark.reference_end = rebase(mark.reference_end);
            mark.body = mark
                .body
                .filter(|body| body.start >= base && body.end <= base + text.chars().count())
                .map(|body| rebase(body.start)..rebase(body.end));
            mark
        })
        .collect();
    let footnotes = chapter
        .footnotes
        .iter()
        .filter(|note| {
            note_marks
                .iter()
                .any(|mark| mark.label == note.number && mark.text == note.text)
        })
        .cloned()
        .collect();
    Chapter {
        index: index.to_string(),
        name: chapter.name.clone(),
        source_path: chapter.source_path.clone(),
        paragraph_ends: chapter
            .paragraph_ends
            .iter()
            .copied()
            .filter(|end| *end > base && within(*end))
            .map(rebase)
            .collect(),
        heading_ends: chapter
            .heading_ends
            .iter()
            .copied()
            .filter(|end| *end > base && within(*end))
            .map(rebase)
            .collect(),
        level: 1,
        footnotes,
        note_marks,
        anchors: chapter
            .anchors
            .iter()
            .filter(|(_, offset)| *offset >= base && *offset <= base + text.chars().count())
            .map(|(id, offset)| (id.clone(), rebase(*offset)))
            .collect(),
        text,
    }
}
