//! Footnote bodies for one chapter, mirroring the Apple fallback parser: only
//! explicitly linked notes are read (`<a href="…#id">` whose target looks like
//! a footnote or note), each target document is bounded, and the result is
//! plain text so no clients need to render markup.
use std::collections::{HashMap, HashSet};
use std::io::{Read, Seek};

use scraper::{ElementRef, Html, Node};
use zip::ZipArchive;

use super::epub_chapter_content::is_note_label;
use super::epub_resources::{read_entry, EpubReadBudget};

/// One footnote body found for a chapter.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Footnote {
    /// The reference label shown in the chapter text, when there is one.
    pub number: Option<String>,
    pub text: String,
}

/// A target document is never larger than this many bytes.
const MAX_TARGET_BYTES: usize = 2 * 1024 * 1024;
/// Notes per chapter and distinct target documents per book.
const MAX_NOTES_PER_CHAPTER: usize = 512;
const MAX_TARGET_DOCUMENTS: usize = 64;
/// A single note body is cut at this many bytes (on a character boundary).
const MAX_NOTE_BYTES: usize = 8 * 1024;

/// Parsed target documents, shared by every chapter of one book so a notes
/// file is read and parsed once.
#[derive(Default)]
pub(super) struct FootnoteTargets {
    documents: HashMap<String, Option<Html>>,
}

/// Cheap pre-check so chapters without any note-like link are never parsed.
fn may_contain_note_links(html: &str) -> bool {
    let lower = html.to_ascii_lowercase();
    lower.contains("href")
        && ["foot", "note", "nota", "rodap"]
            .iter()
            .any(|word| lower.contains(word))
}

/// Whether a link is a note reference: its target says so ("footnote-1", "note2", "nota3",
/// "rodape"), or the markup does (`epub:type="noteref"`, `role="doc-noteref"`).
pub(super) fn is_note_link(
    target_and_fragment: &str,
    epub_type: Option<&str>,
    role: Option<&str>,
) -> bool {
    let marker = target_and_fragment.to_ascii_lowercase();
    ["foot", "note", "nota", "rodap"]
        .iter()
        .any(|word| marker.contains(word))
        || epub_type.is_some_and(|value| value.contains("noteref"))
        || role.is_some_and(|value| value.contains("doc-noteref"))
}

/// Footnotes of one chapter. `chapter_path` is the archive path of the chapter
/// document; link targets are resolved relative to it. Unreadable or oversized
/// targets are skipped: notes are optional and must never fail a book.
#[cfg(test)]
pub(super) fn chapter_footnotes<R: Read + Seek>(
    html: &str,
    chapter_path: &str,
    archive: &mut ZipArchive<R>,
    budget: &mut EpubReadBudget,
    targets: &mut FootnoteTargets,
) -> Vec<Footnote> {
    chapter_footnotes_with_targets(html, chapter_path, archive, budget, targets)
        .into_iter()
        .map(|(note, _)| note)
        .collect()
}

/// Like `chapter_footnotes`, also naming the link fragment each note body was found by, so
/// narration can place the note at its reference.
pub(super) fn chapter_footnotes_with_targets<R: Read + Seek>(
    html: &str,
    chapter_path: &str,
    archive: &mut ZipArchive<R>,
    budget: &mut EpubReadBudget,
    targets: &mut FootnoteTargets,
) -> Vec<(Footnote, String)> {
    if !may_contain_note_links(html) {
        return Vec::new();
    }
    let chapter = Html::parse_document(html);
    let mut notes = Vec::new();
    let mut seen = HashSet::new();
    for anchor in chapter
        .tree
        .root()
        .descendants()
        .filter_map(ElementRef::wrap)
    {
        if notes.len() >= MAX_NOTES_PER_CHAPTER {
            break;
        }
        if anchor.value().name() != "a" {
            continue;
        }
        let Some(href) = anchor.value().attr("href") else {
            continue;
        };
        let Some((target, fragment)) = href.trim().split_once('#') else {
            continue;
        };
        let fragment = percent_decode(fragment);
        if fragment.is_empty() {
            continue;
        }
        let marker = format!("{target}#{fragment}");
        if !is_note_link(
            &marker,
            anchor.value().attr("epub:type"),
            anchor.value().attr("role"),
        ) {
            continue;
        }
        let Some(path) = target_path(chapter_path, target) else {
            continue;
        };
        let body = if path == chapter_path {
            element_text_by_id(&chapter, &fragment)
        } else {
            let Some(document) = targets.document(&path, archive, budget) else {
                continue;
            };
            element_text_by_id(document, &fragment)
        };
        // A body that is only a number is the back link inside a note paragraph (or an empty
        // note), not a note: narrating it would announce a note with nothing to read.
        let Some(text) = body.filter(|text| !is_note_label(text)) else {
            continue;
        };
        let number = collapse(anchor.text());
        let number = (!number.is_empty()).then_some(number);
        let key = format!("{}|{text}", number.as_deref().unwrap_or(""));
        if seen.insert(key) {
            notes.push((Footnote { number, text }, fragment));
        }
    }
    notes
}

/// Hrefs (`path#id`, percent-decoded) of the chapter links that lead to a note rather than to a
/// plain cross-reference: the link says so (note-like target, `noteref` markup, a numeric label)
/// or the element it points at is a note (`aside`, `epub:type`/`role` footnote, note-like class).
/// Clients read this list instead of guessing.
pub(super) fn chapter_note_links<R: Read + Seek>(
    html: &str,
    chapter_path: &str,
    archive: &mut ZipArchive<R>,
    budget: &mut EpubReadBudget,
    targets: &mut FootnoteTargets,
) -> Vec<String> {
    if !html.contains('#') || !html.to_ascii_lowercase().contains("href") {
        return Vec::new();
    }
    let chapter = Html::parse_document(html);
    let mut links = Vec::new();
    let mut seen = HashSet::new();
    for anchor in chapter
        .tree
        .root()
        .descendants()
        .filter_map(ElementRef::wrap)
    {
        if links.len() >= MAX_NOTES_PER_CHAPTER {
            break;
        }
        if anchor.value().name() != "a" {
            continue;
        }
        let Some(href) = anchor.value().attr("href") else {
            continue;
        };
        let Some((target, fragment)) = href.trim().split_once('#') else {
            continue;
        };
        let fragment = percent_decode(fragment);
        if fragment.is_empty() {
            continue;
        }
        let decoded = format!("{}#{fragment}", percent_decode(target.trim()));
        if seen.contains(&decoded) {
            continue;
        }
        let marker = format!("{target}#{fragment}");
        let by_link = is_note_link(
            &marker,
            anchor.value().attr("epub:type"),
            anchor.value().attr("role"),
        ) || is_note_label(&collapse(anchor.text()));
        let is_note = by_link
            || target_path(chapter_path, target).is_some_and(|path| {
                if path == chapter_path {
                    marks_note(&chapter, &fragment)
                } else {
                    targets
                        .document(&path, archive, budget)
                        .is_some_and(|document| marks_note(document, &fragment))
                }
            });
        if is_note {
            seen.insert(decoded.clone());
            links.push(decoded);
        }
    }
    links
}

/// Whether the element with `id`, or one of its ancestors, is marked as a note.
fn marks_note(document: &Html, id: &str) -> bool {
    let Some(element) = document
        .tree
        .root()
        .descendants()
        .filter_map(ElementRef::wrap)
        .find(|element| {
            let value = element.value();
            value.attr("id") == Some(id)
                || value.attr("xml:id") == Some(id)
                || (value.name() == "a" && value.attr("name") == Some(id))
        })
    else {
        return false;
    };
    std::iter::once(element)
        .chain(element.ancestors().filter_map(ElementRef::wrap))
        .any(|node| {
            let value = node.value();
            let has = |attribute: &str, words: &[&str]| {
                value.attr(attribute).is_some_and(|list| {
                    list.split_whitespace()
                        .any(|token| words.contains(&token.to_ascii_lowercase().as_str()))
                })
            };
            value.name() == "aside"
                || has(
                    "epub:type",
                    &[
                        "footnote",
                        "footnotes",
                        "endnote",
                        "endnotes",
                        "rearnote",
                        "rearnotes",
                        "note",
                    ],
                )
                || has(
                    "role",
                    &[
                        "doc-footnote",
                        "doc-endnote",
                        "doc-endnotes",
                        "doc-rearnote",
                    ],
                )
                || value.attr("class").is_some_and(|list| {
                    list.split_whitespace().any(|class| {
                        let class = class.to_ascii_lowercase();
                        class == "note"
                            || class == "notes"
                            || ["footnote", "endnote", "rearnote"]
                                .iter()
                                .any(|word| class.contains(word))
                    })
                })
        })
}

impl FootnoteTargets {
    fn document<R: Read + Seek>(
        &mut self,
        path: &str,
        archive: &mut ZipArchive<R>,
        budget: &mut EpubReadBudget,
    ) -> Option<&Html> {
        if !self.documents.contains_key(path) {
            if self.documents.len() >= MAX_TARGET_DOCUMENTS {
                return None;
            }
            let parsed = read_entry(archive, path, budget)
                .ok()
                .filter(|source| source.len() <= MAX_TARGET_BYTES)
                .map(|source| Html::parse_document(&source));
            self.documents.insert(path.to_owned(), parsed);
        }
        self.documents.get(path).and_then(Option::as_ref)
    }
}

fn target_path(chapter_path: &str, target: &str) -> Option<String> {
    let target = percent_decode(target.trim());
    if target.starts_with('/') || target.contains(['\\', ':', '?']) {
        return None;
    }
    if target.is_empty() {
        return Some(chapter_path.to_owned());
    }
    let mut parts: Vec<&str> = chapter_path.split('/').collect();
    parts.pop();
    for part in target.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop()?;
            }
            other => parts.push(other),
        }
    }
    (!parts.is_empty()).then(|| parts.join("/"))
}

fn element_text_by_id(document: &Html, id: &str) -> Option<String> {
    let element = document
        .tree
        .root()
        .descendants()
        .filter_map(ElementRef::wrap)
        .find(|element| {
            element.value().attr("id") == Some(id) || element.value().attr("xml:id") == Some(id)
        })?;
    let text = match label_link_paragraph(element) {
        // The id is on the number link that opens the note paragraph: the note is the whole
        // paragraph without its leading number.
        Some(paragraph) => {
            let label = collapse(element.text());
            let text = collapse(paragraph.text());
            text.strip_prefix(&label)
                .map(|rest| rest.trim_start().to_owned())
                .unwrap_or(text)
        }
        None => collapse(element.text()),
    };
    if text.is_empty() {
        return None;
    }
    Some(truncate(text, MAX_NOTE_BYTES))
}

/// The paragraph a number link opens (`<p><a id="fn-2">2</a> Body</p>`, the Calibre/InDesign
/// export shape): the link holds only the number, the body follows it as siblings.
fn label_link_paragraph(element: ElementRef<'_>) -> Option<ElementRef<'_>> {
    if element.value().name() != "a" || !is_note_label(&collapse(element.text())) {
        return None;
    }
    let parent = ElementRef::wrap(element.parent()?)?;
    if !matches!(
        parent.value().name(),
        "p" | "div" | "li" | "aside" | "dd" | "td" | "blockquote" | "section"
    ) {
        return None;
    }
    element
        .prev_siblings()
        .all(|sibling| match sibling.value() {
            Node::Text(text) => text.trim().is_empty(),
            Node::Element(_) => false,
            _ => true,
        })
        .then_some(parent)
}

fn collapse<'a>(parts: impl Iterator<Item = &'a str>) -> String {
    parts
        .flat_map(str::split_whitespace)
        .collect::<Vec<_>>()
        .join(" ")
}

fn truncate(mut text: String, limit: usize) -> String {
    if text.len() > limit {
        let mut end = limit;
        while !text.is_char_boundary(end) {
            end -= 1;
        }
        text.truncate(end);
    }
    text
}

fn percent_decode(value: &str) -> String {
    percent_encoding::percent_decode_str(value)
        .decode_utf8()
        .map(|decoded| decoded.into_owned())
        .unwrap_or_else(|_| value.to_owned())
}
