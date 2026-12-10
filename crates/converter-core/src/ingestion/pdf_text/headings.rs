//! Chapter starts without an outline: chapter-marker lines, oversized-chapter cuts and
//! fixed-size sections.

/// True for a line that is only a chapter marker: "Capítulo 3", "CHAPTER IV", "Parte 2" or a
/// lone uppercase Roman numeral.
fn is_heading_line(line: &str) -> bool {
    let line = line.trim();
    let numeral = |w: &str| {
        !w.is_empty()
            && (w.chars().all(|c| c.is_ascii_digit()) && w.len() <= 4
                || w.len() <= 8 && w.chars().all(|c| "IVXLCDMivxlcdm".contains(c)))
    };
    let mut words = line.split_whitespace();
    match (words.next(), words.next(), words.next()) {
        (Some(w), None, None) => w.len() <= 8 && w.chars().all(|c| "IVXLCDM".contains(c)),
        (Some(w), Some(n), None) => {
            let w = w.to_lowercase();
            matches!(
                w.as_str(),
                "capítulo" | "capitulo" | "chapter" | "parte" | "part" | "capítol" | "chapitre"
            ) && numeral(n)
        }
        _ => false,
    }
}

/// "Chapter 3 - Title" on one line. `number` is set for the digits-only chapter number that
/// lets a later "4 - Title" (the word left out) continue the sequence.
struct TitledMarker {
    worded: bool,
    number: Option<u32>,
}

fn titled_marker(line: &str) -> Option<TitledMarker> {
    let line = line.trim();
    if line.chars().count() > 80 {
        return None;
    }
    let (at, separator) = [" - ", " – ", " — ", ": "]
        .iter()
        .filter_map(|s| line.find(s).map(|at| (at, *s)))
        .min()?;
    let (prefix, title) = (line[..at].trim(), line[at + separator.len()..].trim());
    if !is_titleable(title) {
        return None;
    }
    let worded = prefix.split_whitespace().count() == 2 && is_heading_line(prefix);
    let number = prefix.split_whitespace().last()?.parse().ok();
    let bare = number.is_some() && prefix.split_whitespace().count() == 1;
    (worded || bare).then_some(TitledMarker { worded, number })
}

/// A title needs letters or digits: ornaments such as "✤✤✤", "* * *" or "———" never qualify.
fn is_titleable(line: &str) -> bool {
    line.chars().any(char::is_alphanumeric)
}

/// Without an outline, a page whose first line is a chapter marker starts a chapter. Needs at
/// least two such pages, and a page packed with markers (a table of contents) never counts.
/// Falls back to one chapter per page, which stays the navigation anchor.
pub(super) fn heading_starts(pages: &[String]) -> Vec<(usize, String, u32)> {
    let is_marker =
        |line: &str| is_heading_line(line) || titled_marker(line).is_some_and(|m| m.worded);
    let heading = |page: &String, previous: Option<u32>| -> Option<(String, Option<u32>)> {
        let mut lines = page.lines().map(str::trim).filter(|l| !l.is_empty());
        let first = lines.next()?;
        let markers = page.lines().filter(|l| is_marker(l)).count();
        if markers >= 3 {
            return None;
        }
        if let Some(titled) = titled_marker(first) {
            let continues = previous.is_some() && titled.number == previous.map(|n| n + 1);
            return (titled.worded || continues).then(|| (first.to_string(), titled.number));
        }
        if !is_heading_line(first) {
            return None;
        }
        // The real chapter name is the short line right after the marker, if any.
        let name = lines.next().filter(|l| {
            is_titleable(l)
                && !is_marker(l)
                && l.chars().count() <= 60
                && !l.ends_with(['.', ',', ';', ':'])
        });
        let title = match name {
            Some(name) => format!("{first} — {name}"),
            None => first.to_string(),
        };
        Some((title, None))
    };
    let mut previous = None;
    let mut found: Vec<(usize, String)> = Vec::new();
    for (i, page) in pages.iter().enumerate() {
        if let Some((title, number)) = heading(page, previous) {
            previous = number;
            found.push((i, title));
        }
    }
    if found.len() < 2 {
        return Vec::new();
    }
    let mut starts = Vec::new();
    if found[0].0 > 0 {
        starts.push((0, FRONT_MATTER.to_string(), 1));
    }
    starts.extend(found.into_iter().map(|(i, h)| (i, h, 1)));
    starts
}

/// The pages before the first detected chapter, until the book language is known.
pub(crate) const FRONT_MATTER: &str = "Front matter";

const MAX_HEURISTIC_CHARS: usize = 300_000;

/// A heuristic chapter far longer than a book chapter is cut at page boundaries.
pub(super) fn split_oversized(
    starts: Vec<(usize, String, u32)>,
    pages: &[String],
) -> Vec<(usize, String, u32)> {
    let mut out = Vec::new();
    for (i, (start, title, level)) in starts.iter().enumerate() {
        let end = starts.get(i + 1).map_or(pages.len(), |next| next.0);
        let (mut part, mut size) = (1, 0);
        out.push((*start, title.clone(), *level));
        for page in *start..end {
            let len = pages[page].chars().count();
            if size > 0 && size + len > MAX_HEURISTIC_CHARS {
                part += 1;
                out.push((page, format!("{title} ({part})"), *level));
                size = 0;
            }
            size += len;
        }
    }
    out
}

const SECTION_PAGES: usize = 10;
/// Short documents keep one chapter per page, which stays the navigation anchor.
pub(super) const MIN_PAGES_FOR_SECTIONS: usize = 12;

/// No outline and no chapter markers: fixed-size sections titled from their first text line.
pub(super) fn section_starts(pages: &[String], labels: &[String]) -> Vec<(usize, String, u32)> {
    let per_page = |i: usize| (i, format!("Page {}", labels[i]), 1);
    if pages.len() <= MIN_PAGES_FOR_SECTIONS {
        return (0..pages.len()).map(per_page).collect();
    }
    (0..pages.len())
        .step_by(SECTION_PAGES)
        .map(|start| {
            let end = (start + SECTION_PAGES).min(pages.len());
            let title = pages[start..end]
                .iter()
                .flat_map(|p| p.lines())
                .map(str::trim)
                .find(|l| is_titleable(l))
                .map(|l| l.chars().take(60).collect::<String>());
            match title {
                Some(title) => (start, title, 1),
                None => per_page(start),
            }
        })
        .collect()
}
