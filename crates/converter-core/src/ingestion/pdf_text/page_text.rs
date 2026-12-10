//! Page text in reading order: ligatures and blanks, running headers and footers, page joins
//! and paragraph reflow.

/// Lines shorter than this share of the typical line width may end a paragraph.
const SHORT_LINE_RATIO: f64 = 0.7;

/// Maps typographic ligatures to letters, drops NULs and collapses runs of blanks (newlines stay).
pub(super) fn normalize_page(page: &str) -> String {
    let mut out = String::with_capacity(page.len());
    let mut blank = false;
    for ch in page.chars() {
        let mapped = match ch {
            '\0' => continue,
            '\u{fb00}' => "ff",
            '\u{fb01}' => "fi",
            '\u{fb02}' => "fl",
            '\u{fb03}' => "ffi",
            '\u{fb04}' => "ffl",
            '\u{fb05}' | '\u{fb06}' => "st",
            ' ' | '\t' | '\u{a0}' => {
                if !blank {
                    out.push(' ');
                }
                blank = true;
                continue;
            }
            other => {
                blank = false;
                out.push(other);
                continue;
            }
        };
        blank = false;
        out.push_str(mapped);
    }
    out
}

/// Running headers, footers and page numbers repeat on many pages. The first and last line of
/// a page are dropped when the same line (digits aside) leads or ends at least three pages.
/// A layout-tool file slug ("Cap 00_Book.indd 2 04/07/2011"): never narration, anywhere on a page.
fn is_layout_slug(line: &str) -> bool {
    let line = line.to_ascii_lowercase();
    line.contains(".indd") || line.contains(".qxd")
}

pub(super) fn strip_running_lines(pages: &mut [String]) {
    for page in pages.iter_mut() {
        if page.lines().any(is_layout_slug) {
            *page = page
                .lines()
                .filter(|l| !is_layout_slug(l))
                .collect::<Vec<_>>()
                .join("\n");
        }
    }
    if pages.len() < 3 {
        return;
    }
    let key = |line: &str| -> Option<String> {
        let line = line.trim();
        (!line.is_empty() && line.chars().count() <= 80).then(|| {
            line.chars()
                .map(|c| if c.is_ascii_digit() { '#' } else { c })
                .collect()
        })
    };
    let edges = |page: &str| -> Vec<String> {
        let lines: Vec<&str> = page.lines().filter(|l| !l.trim().is_empty()).collect();
        let mut keys = Vec::new();
        for line in [lines.first(), lines.last()].into_iter().flatten() {
            if lines.len() > 1 {
                keys.extend(key(line));
            }
        }
        keys.dedup();
        keys
    };
    let mut counts = std::collections::HashMap::<String, usize>::new();
    for page in pages.iter() {
        for k in edges(page) {
            *counts.entry(k).or_default() += 1;
        }
    }
    let repeated = |k: &str| counts.get(k).is_some_and(|n| *n >= 3);
    for page in pages.iter_mut() {
        let lines: Vec<&str> = page.lines().collect();
        let first = lines.iter().position(|l| !l.trim().is_empty());
        let last = lines.iter().rposition(|l| !l.trim().is_empty());
        if first == last {
            continue;
        }
        let kept: Vec<&str> = lines
            .iter()
            .enumerate()
            .filter(|(i, l)| {
                !((Some(*i) == first || Some(*i) == last) && key(l).is_some_and(|k| repeated(&k)))
            })
            .map(|(_, l)| *l)
            .collect();
        *page = kept.join("\n").trim().to_string();
    }
}

/// A page break is a paragraph break unless it visibly cuts a sentence: the page stops on a
/// letter, comma or hyphen and the next one opens in lowercase. Such a cut is a soft wrap.
pub(super) fn join_pages(pages: &[String]) -> String {
    let mut out = String::new();
    for (i, page) in pages.iter().enumerate() {
        if i > 0 {
            let cut = out.ends_with(|c: char| c.is_alphabetic() || c == ',' || c == '-')
                && page.starts_with(char::is_lowercase);
            out.push_str(if cut { "\n" } else { "\n\n" });
        }
        out.push_str(page);
    }
    out
}

/// `pdf_extract` emits one `\n` per visual line. A lone `\n` is a soft wrap (joined with a
/// space, or glued back when a hyphenated word is split) unless it is a real paragraph end:
/// the next line opens with a dialogue dash, or the line is well short of the page width and
/// ends a sentence. Runs of two or more `\n` stay paragraph breaks. Returns the reflowed text
/// and its paragraph ends (in chars), consistent with that text.
pub(super) fn reflow_paragraphs(text: &str) -> (String, Vec<usize>) {
    let lines: Vec<&str> = text.split('\n').collect();
    let mut widths: Vec<usize> = lines
        .iter()
        .map(|line| line.trim().chars().count())
        .filter(|width| *width > 0)
        .collect();
    widths.sort_unstable();
    let typical = widths
        .get(widths.len().saturating_mul(3) / 4)
        .copied()
        .unwrap_or(0) as f64;
    let mut out = String::new();
    let mut ends = Vec::new();
    let mut count = 0usize;
    let push = |out: &mut String, count: &mut usize, piece: &str| {
        out.push_str(piece);
        *count += piece.chars().count();
    };
    for (i, line) in lines.iter().enumerate() {
        let line = line.trim_end_matches('\r');
        push(&mut out, &mut count, line);
        let Some(next) = lines.get(i + 1) else {
            break;
        };
        let current = line.trim_end();
        let next_start = next.trim_start();
        if line.trim().is_empty() || next_start.is_empty() {
            // Part of a blank-line run: keep the separators verbatim.
            if !line.trim().is_empty() && ends.last() != Some(&count) {
                ends.push(count);
            }
            push(&mut out, &mut count, "\n");
            continue;
        }
        let hyphenated = current.ends_with('-')
            && current
                .chars()
                .rev()
                .nth(1)
                .is_some_and(char::is_alphabetic)
            && next_start.chars().next().is_some_and(char::is_lowercase);
        let dialogue = next_start.starts_with('\u{2014}');
        let short_sentence_end = (current.chars().count() as f64) < typical * SHORT_LINE_RATIO
            && current.ends_with(['.', '!', '?', ':', '\u{2026}']);
        if dialogue || short_sentence_end {
            ends.push(count);
            push(&mut out, &mut count, "\n");
        } else if hyphenated {
            out.truncate(out.trim_end().len() - 1);
            count = out.chars().count();
        } else {
            out.truncate(out.trim_end().len());
            count = out.chars().count();
            push(&mut out, &mut count, " ");
            // The soft wrap carried no paragraph end; the trailing space keeps words apart.
        }
    }
    // A blank-line run ends the paragraph before it, handled above; close the final one.
    let total = out.chars().count();
    if ends.last() != Some(&total) {
        ends.push(total);
    }
    (out, ends)
}
