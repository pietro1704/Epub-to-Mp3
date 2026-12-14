//! Chapters that only show up as files with a common opening layout.
//!
//! Some size-split editions give each chapter its own spine file with no heading or number, and
//! the navigation names only the surrounding parts. What marks them is a first paragraph styled
//! with a class that is used nowhere but at the top of a file.
use super::{epub_chapter_content::block_classes, same_logical_file, Chapter};
use crate::toc::TocItem;
use std::collections::{HashMap, HashSet};

/// Fewer files than this sharing an opening class is a coincidence, not a layout.
const MIN_OPENINGS: usize = 3;

/// A spine document before continuation files are folded into their chapter.
pub(super) struct Document {
    pub chapter: Chapter,
    /// The navigation never names this file and it follows a file of the same split series.
    pub continues: bool,
    /// Classes of its text paragraphs, in reading order.
    pub classes: Vec<Option<String>>,
}

impl Document {
    pub(super) fn new(chapter: Chapter, continues: bool, html: &str) -> Self {
        Self {
            chapter,
            continues,
            classes: block_classes(html),
        }
    }
}

/// True when `path` is an unnamed part of the series of the chapter `previous` belongs to.
pub(super) fn is_continuation(previous: Option<&Document>, path: &str) -> bool {
    previous.is_some_and(|previous| {
        !previous.chapter.text.trim().is_empty()
            && same_logical_file(&previous.chapter.source_path, path)
    })
}

/// Folds continuation files into their chapter. When unnamed files open like chapters, each stays
/// a chapter of its own, is named by its position among the openings and joins the contents.
pub(super) fn assemble(
    documents: Vec<Document>,
    toc: &mut Vec<TocItem>,
    language: Option<&str>,
    keep_files: bool,
) -> Vec<Chapter> {
    let opening = opening_class(&documents);
    let opens = |document: &Document| {
        opening.is_some() && document.classes.first().cloned().flatten() == opening
    };
    let mut chapters: Vec<Chapter> = Vec::new();
    let mut number = 0;
    for document in documents {
        let opens = opens(&document);
        number += usize::from(opens);
        let Document {
            mut chapter,
            continues,
            ..
        } = document;
        if continues && opens {
            chapter.name = format!("{} {number}", chapter_word(language));
            if let Some(previous) = chapters.last() {
                add_entry(toc, &previous.source_path, &chapter);
            }
        } else if continues && !keep_files {
            if let Some(previous) = chapters.last_mut() {
                append(previous, chapter);
                continue;
            }
        }
        chapters.push(chapter);
    }
    chapters
}

/// The class that opens the most files and never styles a later paragraph, provided it opens
/// enough of the files that would otherwise disappear into another chapter.
fn opening_class(documents: &[Document]) -> Option<String> {
    let later: HashSet<&str> = documents
        .iter()
        .flat_map(|document| document.classes.iter().skip(1).flatten())
        .map(String::as_str)
        .collect();
    let mut hidden: HashMap<&str, usize> = HashMap::new();
    for document in documents.iter().filter(|document| document.continues) {
        if let Some(Some(class)) = document.classes.first() {
            if !later.contains(class.as_str()) {
                *hidden.entry(class).or_default() += 1;
            }
        }
    }
    hidden
        .into_iter()
        .filter(|(_, count)| *count >= MIN_OPENINGS)
        .max_by(|a, b| a.1.cmp(&b.1).then_with(|| b.0.cmp(a.0)))
        .map(|(class, _)| class.to_owned())
}

/// Lists `chapter` right after the entry of the file at `previous`, at the same depth.
fn add_entry(toc: &mut Vec<TocItem>, previous: &str, chapter: &Chapter) {
    fn insert(items: &mut Vec<TocItem>, previous: &str, chapter: &Chapter) -> bool {
        for position in (0..items.len()).rev() {
            if insert(&mut items[position].children, previous, chapter) {
                return true;
            }
            let file = items[position].href.split('#').next().unwrap_or_default();
            if previous == file || previous.ends_with(&format!("/{file}")) {
                let level = items[position].level;
                items.insert(
                    position + 1,
                    TocItem {
                        title: chapter.name.clone(),
                        href: chapter.source_path.clone(),
                        level,
                        children: Vec::new(),
                    },
                );
                return true;
            }
        }
        false
    }
    insert(toc, previous, chapter);
}

fn chapter_word(language: Option<&str>) -> &'static str {
    let primary = language
        .and_then(|tag| tag.split(['-', '_']).next())
        .unwrap_or_default()
        .to_ascii_lowercase();
    match primary.as_str() {
        "pt" | "es" => "Capítulo",
        "fr" => "Chapitre",
        "it" => "Capitolo",
        "de" => "Kapitel",
        _ => "Chapter",
    }
}

/// Appends a continuation file to its chapter on the same text axis.
fn append(previous: &mut Chapter, next: Chapter) {
    let base = previous.text.chars().count() + 1;
    previous.text.push(' ');
    previous.text.push_str(&next.text);
    previous
        .paragraph_ends
        .extend(next.paragraph_ends.iter().map(|end| end + base));
    previous
        .heading_ends
        .extend(next.heading_ends.iter().map(|end| end + base));
    previous
        .language_spans
        .extend(next.language_spans.into_iter().map(|mut span| {
            span.start += base;
            span.end += base;
            span
        }));
    previous
        .note_marks
        .extend(next.note_marks.into_iter().map(|mut mark| {
            mark.reference_end += base;
            mark.body = mark.body.map(|body| body.start + base..body.end + base);
            mark
        }));
    previous.anchors.extend(
        next.anchors
            .into_iter()
            .map(|(id, offset)| (id, offset + base)),
    );
    previous.footnotes.extend(next.footnotes);
    previous.note_links.extend(next.note_links);
}
