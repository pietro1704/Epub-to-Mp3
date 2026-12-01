//! Places the physical pages of a PDF on the narration axis of its chapters, for every client.
//! A client extracts the page texts with its own PDF library. Matching is literal and ordered
//! across pages, so a repeated paragraph cannot resolve to an earlier occurrence, and a page
//! that does not match stays unmapped.
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use unicode_normalization::{char::is_combining_mark, UnicodeNormalization};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Request {
    chapters: Vec<Chapter>,
    page_texts: Vec<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Chapter {
    /// `page-N`, the first page of the chapter, counted from one.
    source_path: String,
    text: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Response {
    pages: Vec<Page>,
    /// Pages with nothing to narrate, such as an image cover or a blank page.
    textless_pages: Vec<usize>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Page {
    page: usize,
    chapter_index: usize,
    /// Unicode scalars in the chapter text.
    chapter_length: usize,
    /// One entry per matched letter or digit, run-length encoded as
    /// `[display, chapter, speech, count]`: all three offsets grow by one along a run.
    /// `display` is UTF-16 in the page, `chapter` UTF-16 and `speech` scalars in the chapter.
    runs: Vec<[usize; 4]>,
}

/// Letters and digits only, folded, with where each kept UTF-16 unit came from.
#[derive(Default)]
struct Folded {
    text: Vec<u16>,
    /// UTF-16 offsets in the source.
    offsets: Vec<usize>,
    /// Scalar offsets in the source.
    scalars: Vec<usize>,
}

#[derive(Default)]
struct Folder(HashMap<char, Vec<u16>>);

impl Folder {
    fn fold(&mut self, text: &str) -> Folded {
        let mut result = Folded::default();
        let mut offset = 0;
        for (scalar, character) in text.chars().enumerate() {
            let mut keep = |unit: u16| {
                result.text.push(unit);
                result.offsets.push(offset);
                result.scalars.push(scalar);
            };
            if character.is_ascii() {
                if character.is_ascii_alphanumeric() {
                    keep(character.to_ascii_lowercase() as u16);
                }
            } else {
                self.0
                    .entry(character)
                    .or_insert_with(|| {
                        std::iter::once(character)
                            .nfkd()
                            .filter(|part| !is_combining_mark(*part))
                            .flat_map(char::to_lowercase)
                            .filter(|part| !is_combining_mark(*part) && part.is_alphanumeric())
                            .collect::<String>()
                            .encode_utf16()
                            .collect()
                    })
                    .iter()
                    .copied()
                    .for_each(keep);
            }
            offset += character.len_utf16();
        }
        result
    }
}

/// Where a page sits in the narration: for each matched unit, its page and narration positions.
struct Placement {
    display: Vec<usize>,
    narration: Vec<usize>,
    end: usize,
}

/// The first occurrence of `needle` that lies wholly inside `from..to`.
fn find(haystack: &[u16], needle: &[u16], from: usize, to: usize) -> Option<usize> {
    let first = *needle.first()?;
    let last_start = to.min(haystack.len()).checked_sub(needle.len())?;
    (from..=last_start)
        .find(|&at| haystack[at] == first && haystack[at..at + needle.len()] == *needle)
}

/// A page shorter than this many units matches by chance far down the narration.
const SHORT_PAGE: usize = 8;
/// How far past the previous page such a page may start.
const SHORT_PAGE_REACH: usize = 64;

fn locate(folder: &mut Folder, page: &str, narration: &[u16], cursor: usize) -> Option<Placement> {
    for (attempt, candidate) in candidates(page).iter().enumerate() {
        let shown = folder.fold(candidate);
        // A trimmed leftover such as a lone page number would match anywhere.
        if shown.text.len() < if attempt == 0 { 1 } else { SHORT_PAGE } {
            continue;
        }
        let limit = if shown.text.len() < SHORT_PAGE {
            cursor + shown.text.len() + SHORT_PAGE_REACH
        } else {
            narration.len()
        };
        if let Some(at) = find(narration, &shown.text, cursor, limit) {
            let end = at + shown.text.len();
            return Some(Placement {
                display: shown.offsets,
                narration: (at..end).collect(),
                end,
            });
        }
    }
    None
}

/// The two text extractors may disagree on a few lines of a page. The lines that do match, in
/// reading order and close together, still place the page when they are most of it.
fn locate_by_lines(
    folder: &mut Folder,
    page: &str,
    narration: &[u16],
    cursor: usize,
) -> Option<Placement> {
    let mut placement = Placement {
        display: Vec::new(),
        narration: Vec::new(),
        end: cursor,
    };
    let page_length = folder.fold(page).text.len();
    let (mut line_start, mut total, mut reach) = (0, 0, narration.len());
    let mut unmatched = Vec::new();
    for line in page.split('\n') {
        let start = line_start;
        line_start += line.encode_utf16().count() + 1;
        let shown = folder.fold(line);
        let length = shown.text.len();
        total += length;
        // A short line is only trusted where the previous one ended.
        let limit = if length >= 8 {
            reach.min(narration.len())
        } else {
            (placement.end + length).min(narration.len())
        };
        if length == 0
            || (placement.narration.is_empty() && length < 8)
            || limit < placement.end + length
        {
            continue;
        }
        let offsets: Vec<usize> = shown.offsets.iter().map(|offset| start + offset).collect();
        let Some(at) = find(narration, &shown.text, placement.end, limit) else {
            unmatched.push((shown.text, offsets, placement.end));
            continue;
        };
        if placement.narration.is_empty() {
            reach = at + page_length * 2;
        }
        placement.display.extend(offsets);
        placement.narration.extend(at..at + length);
        placement.end = at + length;
    }
    for (line, offsets, gap) in unmatched {
        place_split(&line, &offsets, gap, narration, &mut placement);
    }
    (!placement.narration.is_empty() && placement.narration.len() * 10 >= total * 7)
        .then_some(placement)
}

/// An extractor may return both ends of a paragraph as one line and its middle as the following
/// ones. Such a line is placed only when its two parts enclose lines already matched, with no gap.
fn place_split(
    line: &[u16],
    offsets: &[usize],
    gap: usize,
    narration: &[u16],
    placement: &mut Placement,
) {
    let matched = &placement.narration;
    let Some(first) = matched.iter().position(|&unit| unit >= gap) else {
        return;
    };
    let head = matched[first] - gap;
    if head < 4 || line.len() < head + 4 || narration[gap..gap + head] != line[..head] {
        return;
    }
    let tail = line.len() - head;
    let mut index = first;
    while index + 1 < matched.len() && matched[index + 1] == matched[index] + 1 {
        index += 1;
    }
    let resume = matched[index] + 1;
    let bound = matched.get(index + 1).copied().unwrap_or(narration.len());
    if resume + tail > narration.len().min(bound)
        || narration[resume..resume + tail] != line[head..]
    {
        return;
    }
    let after = index + 1;
    placement
        .narration
        .splice(after..after, resume..resume + tail);
    placement
        .display
        .splice(after..after, offsets[head..].iter().copied());
    placement.narration.splice(first..first, gap..gap + head);
    placement
        .display
        .splice(first..first, offsets[..head].iter().copied());
    placement.end = placement.end.max(resume + tail);
}

/// The page as shown, then without what the narration may leave out: layout slugs and a repeated
/// first or last line (running header, page number). Lines are blanked in place, so UTF-16
/// offsets still point into the page.
fn candidates(page: &str) -> Vec<String> {
    let lines: Vec<&str> = page.split('\n').collect();
    let slug = |line: &str| {
        let lower = line.to_lowercase();
        lower.contains(".indd") || lower.contains(".qxd")
    };
    let content: Vec<usize> = (0..lines.len())
        .filter(|&i| !lines[i].trim().is_empty() && !slug(lines[i]))
        .collect();
    let mut result = vec![page.to_owned()];
    let (Some(&first), Some(&last)) = (content.first(), content.last()) else {
        return result;
    };
    for edges in [vec![], vec![last], vec![first], vec![first, last]] {
        let blanked: Vec<String> = lines
            .iter()
            .enumerate()
            .map(|(i, line)| {
                if slug(line) || edges.contains(&i) {
                    " ".repeat(line.encode_utf16().count())
                } else {
                    (*line).to_owned()
                }
            })
            .collect();
        result.push(blanked.join("\n"));
    }
    result
}

fn start_page(chapter: &Chapter) -> Option<usize> {
    chapter
        .source_path
        .strip_prefix("page-")?
        .parse::<usize>()
        .ok()?
        .checked_sub(1)
}

fn runs(placement: &Placement, canonical: &Folded) -> Vec<[usize; 4]> {
    let mut result: Vec<[usize; 4]> = Vec::new();
    for (&display, &unit) in placement.display.iter().zip(&placement.narration) {
        let (chapter, speech) = (canonical.offsets[unit], canonical.scalars[unit]);
        match result.last_mut() {
            Some([d, c, s, n]) if display == *d + *n && chapter == *c + *n && speech == *s + *n => {
                *n += 1
            }
            _ => result.push([display, chapter, speech, 1]),
        }
    }
    result
}

fn build(request: &Request) -> Response {
    let mut folder = Folder::default();
    let page_count = request.page_texts.len();
    let mut pages = std::collections::BTreeMap::new();
    for (chapter_index, chapter) in request.chapters.iter().enumerate() {
        let Some(start) = start_page(chapter).filter(|&start| start < page_count) else {
            continue;
        };
        let end = request
            .chapters
            .get(chapter_index + 1)
            .and_then(start_page)
            .unwrap_or(page_count)
            .min(page_count);
        if end <= start {
            continue;
        }
        let canonical = folder.fold(&chapter.text);
        let chapter_length = chapter.text.chars().count();
        let mut cursor = 0;
        for page in start..end {
            let text = &request.page_texts[page];
            let Some(found) = locate(&mut folder, text, &canonical.text, cursor)
                .or_else(|| locate_by_lines(&mut folder, text, &canonical.text, cursor))
            else {
                continue;
            };
            pages.insert(
                page,
                Page {
                    page,
                    chapter_index,
                    chapter_length,
                    runs: runs(&found, &canonical),
                },
            );
            cursor = found.end;
        }
    }
    Response {
        pages: pages.into_values().collect(),
        textless_pages: (0..page_count)
            .filter(|&page| folder.fold(&request.page_texts[page]).text.is_empty())
            .collect(),
    }
}

/// JSON in, JSON out: `{chapters:[{sourcePath,text}],pageTexts:[..]}` becomes
/// `{pages:[{page,chapterIndex,chapterLength,runs}],textlessPages:[..]}`.
pub fn pdf_reading_map_json(request: &str) -> Result<String, serde_json::Error> {
    serde_json::to_string(&build(&serde_json::from_str(request)?))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn map(chapters: &[&str], pages: &[&str]) -> serde_json::Value {
        let chapters: Vec<_> = chapters
            .iter()
            .map(|text| serde_json::json!({"sourcePath": "page-1", "text": text}))
            .collect();
        let request = serde_json::json!({"chapters": chapters, "pageTexts": pages});
        serde_json::from_str(&pdf_reading_map_json(&request.to_string()).unwrap()).unwrap()
    }

    #[test]
    fn repeated_pages_stay_distinct_on_utf16_and_scalar_axes() {
        let value = map(
            &["😀Ab\n\nSame text.\n\nSame text."],
            &["😀Ab", "Same text.", "Same text.", "Unrelated words", " \n"],
        );
        let pages = value["pages"].as_array().unwrap();
        assert_eq!(pages.len(), 3);
        assert_eq!(pages[0]["runs"][0], serde_json::json!([2, 2, 1, 2]));
        assert_eq!(pages[1]["runs"][0], serde_json::json!([0, 6, 5, 4]));
        assert_eq!(pages[2]["runs"][0], serde_json::json!([0, 18, 17, 4]));
        assert_eq!(value["textlessPages"], serde_json::json!([4]));
    }

    #[test]
    fn folds_accents_ligatures_and_ignores_running_lines() {
        let value = map(
            &["Ação and the final word"],
            &["My Book Title\nacao and the ﬁnal word\n7"],
        );
        assert_eq!(
            value["pages"][0]["runs"][0],
            serde_json::json!([14, 0, 0, 4])
        );
    }

    #[test]
    fn a_page_with_one_different_line_is_placed_and_an_unrelated_page_is_not() {
        let narration = "Keeps the boat close.\nProud and serious.\nFollows the lantern across.";
        let shown = "Keeps the boat close.\nTall and stern.\nFollows the lantern across.";
        assert_eq!(
            map(&[narration], &[shown])["pages"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
        let other = "A completely different story.\nNothing here matches at all.";
        assert!(map(&[narration], &[other])["pages"]
            .as_array()
            .unwrap()
            .is_empty());
    }

    #[test]
    fn a_short_page_does_not_jump_the_narration_ahead() {
        let story = "The first page tells of the harbour.\nThe second page follows the lantern \
                     across the water.\nThe third page counts 12 boats before the night ends \
                     and the long walk home begins at last.\nChapter 7 closes the story.";
        let value = map(
            &[story],
            &[
                "The first page tells of the harbour.",
                "7",
                "The second page follows the lantern across the water.",
                "The third page counts 12 boats before the night ends and the long walk \
                 home begins at last.",
            ],
        );
        let placed: Vec<_> = value["pages"]
            .as_array()
            .unwrap()
            .iter()
            .map(|page| page["page"].as_u64().unwrap())
            .collect();
        assert_eq!(placed, [0, 2, 3]);
    }
}
