//! TOC titles, levels and hierarchy indices for chapter files.
use crate::toc::TocItem;
use std::collections::HashMap;

fn flatten_toc(item: &TocItem) -> Vec<&TocItem> {
    let mut items = vec![item];
    for child in &item.children {
        items.extend(flatten_toc(child));
    }
    items
}

/// A well-formed roman numeral in one letter case: "XIV" and "xiv", not "Civil", "Mil" or "Mix".
fn is_roman_numeral(title: &str) -> bool {
    let upper = title.to_ascii_uppercase();
    if upper.is_empty() || (title != upper && title != title.to_ascii_lowercase()) {
        return false;
    }
    const VALUES: [(u32, &str); 13] = [
        (1000, "M"),
        (900, "CM"),
        (500, "D"),
        (400, "CD"),
        (100, "C"),
        (90, "XC"),
        (50, "L"),
        (40, "XL"),
        (10, "X"),
        (9, "IX"),
        (5, "V"),
        (4, "IV"),
        (1, "I"),
    ];
    let mut rest = upper.as_str();
    let mut value = 0;
    // Greedy parse, then the canonical spelling of that value must be the title itself.
    while let Some((number, symbol)) = VALUES.iter().find(|(_, symbol)| rest.starts_with(symbol)) {
        value += number;
        rest = &rest[symbol.len()..];
    }
    if !rest.is_empty() || value == 0 || value > 3999 {
        return false;
    }
    let mut canonical = String::new();
    let mut left = value;
    for (number, symbol) in VALUES {
        while left >= number {
            canonical.push_str(symbol);
            left -= number;
        }
    }
    canonical == upper
}

/// A bare number, roman numeral or single letter: a label, not a title.
fn is_label_title(title: &str) -> bool {
    let title = title.trim();
    title.chars().all(|c| c.is_ascii_digit() || c == '.')
        || is_roman_numeral(title)
        || title.chars().count() == 1
}

/// The first non-empty TOC title of the file; a numeric label only when no real title exists.
pub(in crate::epub) fn toc_title_for(toc: &[TocItem], key: &str) -> Option<String> {
    let titles: Vec<&str> = toc
        .iter()
        .flat_map(flatten_toc)
        .filter(|item| item.href.split('#').next().unwrap_or_default() == key)
        .map(|item| item.title.as_str())
        .filter(|title| !title.is_empty())
        .collect();
    titles
        .iter()
        .find(|title| !is_label_title(title))
        .or(titles.first())
        .map(|title| (*title).to_owned())
}

/// Like `toc_title_for`, but a label ("1") that other files also use is prefixed with the
/// title of its closest titled parent ("Part I - 1").
pub(in crate::epub) fn toc_qualified_title(toc: &[TocItem], key: &str) -> Option<String> {
    let title = toc_title_for(toc, key)?;
    if !is_label_title(&title) {
        return Some(title);
    }
    // (file, parent title) of every entry carrying this exact label.
    fn walk<'a>(
        items: &'a [TocItem],
        parent: &'a str,
        label: &str,
        out: &mut Vec<(&'a str, &'a str)>,
    ) {
        for item in items {
            if item.title == label {
                out.push((item.href.split('#').next().unwrap_or_default(), parent));
            }
            walk(&item.children, &item.title, label, out);
        }
    }
    let mut same = Vec::new();
    walk(toc, "", &title, &mut same);
    let files: std::collections::HashSet<&str> = same.iter().map(|(file, _)| *file).collect();
    if files.len() < 2 {
        return Some(title);
    }
    match same.iter().find(|(file, _)| *file == key) {
        Some((_, parent)) if !parent.is_empty() => Some(format!("{parent} - {title}")),
        _ => Some(title),
    }
}

/// Caps each chapter's level at one below the deepest level seen so far, so a jump from level 1
/// to level 4 keeps the nesting depth instead of the number of skipped wrappers.
pub(in crate::epub) fn compact_levels(levels: &mut [u32]) {
    // (original level, compacted level) of the open ancestors.
    let mut open: Vec<(u32, u32)> = Vec::new();
    for level in levels.iter_mut() {
        while open.last().is_some_and(|(original, _)| *original > *level) {
            open.pop();
        }
        let top = open.last().copied();
        let compacted = match top {
            Some((original, compacted)) if original == *level => compacted,
            Some((_, compacted)) => compacted + 1,
            None => 1,
        };
        if top.map_or(true, |(original, _)| original != *level) {
            open.push((*level, compacted));
        }
        *level = compacted;
    }
}

pub(in crate::epub) fn hierarchy_indices(toc: &[TocItem]) -> HashMap<String, String> {
    let mut m = HashMap::new();
    for (i, x) in toc.iter().enumerate() {
        walk_indices(x, &(i + 1).to_string(), &mut m)
    }
    m
}
fn walk_indices(x: &TocItem, index: &str, m: &mut HashMap<String, String>) {
    if let Some(k) = x.href.split('#').next() {
        if !k.is_empty() {
            m.entry(k.into()).or_insert(index.into());
        }
    }
    for (i, c) in x.children.iter().enumerate() {
        walk_indices(c, &format!("{}.{}", index, i + 1), m)
    }
}
pub(in crate::epub) fn toc_levels(toc: &[TocItem]) -> HashMap<String, u32> {
    let mut m = HashMap::new();
    fn walk(x: &TocItem, m: &mut HashMap<String, u32>) {
        if let Some(k) = x.href.split('#').next() {
            if !k.is_empty() {
                let l = x.level;
                m.entry(k.into())
                    .and_modify(|v| *v = (*v).min(l))
                    .or_insert(l);
            }
        }
        for c in &x.children {
            walk(c, m)
        }
    }
    for x in toc {
        walk(x, &mut m)
    }
    m
}

#[cfg(test)]
mod label_tests {
    use super::*;

    fn item(title: &str, href: &str) -> TocItem {
        TocItem {
            title: title.to_owned(),
            href: href.to_owned(),
            level: 0,
            children: Vec::new(),
        }
    }

    #[test]
    fn a_word_made_of_roman_letters_is_a_title_not_a_label() {
        for word in ["Civil", "Mil", "Mim", "Mix", "Di", "Dill", "Lixo"] {
            assert!(!is_label_title(word), "{word} is a title");
        }
        let toc = [
            item("Civil", "c1.xhtml#a"),
            item("Capítulo Um", "c1.xhtml#b"),
        ];
        assert_eq!(toc_title_for(&toc, "c1.xhtml").as_deref(), Some("Civil"));
    }

    #[test]
    fn well_formed_roman_numerals_and_numbers_stay_labels() {
        for label in ["I", "IV", "XIV", "MCMXCIV", "xii", "7", "2.1", "A"] {
            assert!(is_label_title(label), "{label} is a label");
        }
        let toc = [item("XII", "c1.xhtml#a"), item("Capítulo Um", "c1.xhtml#b")];
        assert_eq!(
            toc_title_for(&toc, "c1.xhtml").as_deref(),
            Some("Capítulo Um")
        );
    }
}
