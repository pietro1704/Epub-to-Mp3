//! Contents from headings for books whose navigation does not divide the text.
use super::Chapter;
use crate::toc::TocItem;

/// Builds the contents of a one-document book from the headings in its text. The document stays
/// one chapter (clients map chapters one to one with source files); each heading becomes an
/// anchor of that chapter and a contents entry pointing at it. Returns `None`, leaving the
/// chapter alone, when the navigation already lists more than one entry or the text has fewer
/// than two headings.
pub(super) fn headings_toc(chapters: &mut [Chapter], toc: &[TocItem]) -> Option<Vec<TocItem>> {
    let [chapter] = chapters else {
        return None;
    };
    if toc.iter().map(count_items).sum::<usize>() > 1 || chapter.heading_ends.len() < 2 {
        return None;
    }
    let chars: Vec<char> = chapter.text.chars().collect();
    let mut anchors = Vec::new();
    let mut items = Vec::new();
    for &end in &chapter.heading_ends {
        // A heading starts where the previous paragraph ended, after any whitespace.
        let mut start = chapter
            .paragraph_ends
            .iter()
            .copied()
            .filter(|paragraph| *paragraph < end)
            .max()
            .unwrap_or(0);
        while start < end && chars.get(start).is_some_and(|c| c.is_whitespace()) {
            start += 1;
        }
        let title: String = chars.get(start..end.min(chars.len()))?.iter().collect();
        let title = title.trim().to_string();
        if title.is_empty() {
            continue;
        }
        let id = format!("heading-{}", items.len() + 1);
        items.push(TocItem {
            title,
            href: format!("{}#{id}", chapter.source_path),
            level: 1,
            children: Vec::new(),
        });
        anchors.push((id, start));
    }
    if items.len() < 2 {
        return None;
    }
    chapter.anchors.extend(anchors);
    Some(items)
}

fn count_items(item: &TocItem) -> usize {
    1 + item.children.iter().map(count_items).sum::<usize>()
}
